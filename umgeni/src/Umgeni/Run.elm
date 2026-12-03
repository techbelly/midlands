module Umgeni.Run exposing (Token, run)

{-| The IR, run: a process given its parameters and a whole stream, and the
stream it makes of it. Nothing is compiled; each statement is done as it is
read. It is slow, and enough to see a library work.

A token is so many numbers. A truth value is 1 or 0, and anything but 0 is
true. Reading what is not there (a slot past the end, a local never bound)
gives NaN: IR that elaboration made does not.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Umgeni.Ir as Ir exposing (Kernel, Process(..), ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Results as Results
import Umgeni.Scalar as Scalar


type alias Token =
    List Float


run : Ir.Module -> String -> List Float -> List Token -> Result String (List Token)
run program name params input =
    let
        processes =
            Dict.fromList (List.map (\each -> ( Ir.processName each, each )) program.processes)
    in
    process processes name params input



-- PIPELINES: each stage takes the stream the one before it left


type alias Processes =
    Dict String Process


process : Processes -> String -> List Float -> List Token -> Result String (List Token)
process processes name params input =
    case Dict.get name processes of
        Just (KernelProcess found) ->
            Ok (kernel found params input)

        Just (PipelineProcess pipeline) ->
            stages processes params pipeline.stages input

        Just (FusedProcess fused) ->
            Results.fold (fusedRun processes params) input fused.runs

        Nothing ->
            Err ("there is no process '" ++ name ++ "' to run")


{-| A run of a fused pipeline: its kernels are there to be run, with no
name to look up.
-}
fusedRun : Processes -> List Float -> Ir.Run -> List Token -> Result String (List Token)
fusedRun processes params fused input =
    case fused of
        Ir.Kernels kernels ->
            Ok (List.foldl (\each tokens -> kernel each.kernel (arguments params each.args) tokens) input kernels)

        Ir.Whole whole ->
            stage processes params whole input


stages : Processes -> List Float -> List Stage -> List Token -> Result String (List Token)
stages processes params list input =
    Results.fold (stage processes params) input list


stage : Processes -> List Float -> Stage -> List Token -> Result String (List Token)
stage processes params which input =
    case which of
        Named name args ->
            process processes name (arguments params args) input

        Identity ->
            Ok input

        Reverse ->
            Ok (List.reverse input)

        SortBy keys ->
            Ok (sortedBy keys input)

        GroupBy keys _ ->
            -- key order is all GroupBy promises, and a sort gives it
            Ok (sortedBy keys input)

        ReduceBy _ keys fields ->
            Ok (reduced keys (Dict.fromList fields) input)

        DupCat first second ->
            Result.map2 (++) (stages processes params first input) (stages processes params second input)

        DupZip first second ->
            Result.map2 (List.map2 (++)) (stages processes params first input) (stages processes params second input)


{-| A stage's arguments, which are worked out from the parameters of the
pipeline it is in.
-}
arguments : List Float -> List (List ScalarExpr) -> List Float
arguments params args =
    List.map (expr (reading params)) (List.concat args)


{-| By the keys, the first the major one; tokens with the same keys stay in
the order they came.
-}
sortedBy : List Int -> List Token -> List Token
sortedBy keys tokens =
    List.sortBy (keyOf keys) tokens


keyOf : List Int -> Token -> List Float
keyOf keys token =
    List.map (\key -> slot key token) keys



-- REDUCTION


{-| The operator of each field a reduction combines, by the field's slot.
An operator is an expression over #ra, what there is so far, and #rb, the
newcomer's.
-}
type alias Operators =
    Dict Int ScalarExpr


{-| A reduction part way along the stream: the group in hand, its tokens
so far made one, and the groups that are finished (latest first).
-}
type alias Reducing =
    { group : Token
    , finished : List Token
    }


{-| Neighbours with the same keys made one token: each reduced field by its
operator, the other fields as the first token had them.
-}
reduced : List Int -> Operators -> List Token -> List Token
reduced keys operators tokens =
    case tokens of
        [] ->
            []

        first :: rest ->
            let
                reducing =
                    List.foldl (reduceNext keys operators) { group = first, finished = [] } rest
            in
            List.reverse (reducing.group :: reducing.finished)


reduceNext : List Int -> Operators -> Token -> Reducing -> Reducing
reduceNext keys operators token reducing =
    if keyOf keys reducing.group == keyOf keys token then
        { reducing | group = merged operators reducing.group token }

    else
        { group = token, finished = reducing.group :: reducing.finished }


merged : Operators -> Token -> Token -> Token
merged operators soFar newcomer =
    List.indexedMap
        (\index value ->
            case Dict.get index operators of
                Just operator ->
                    expr (combining value (slot index newcomer)) operator

                Nothing ->
                    value
        )
        soFar


{-| What a reduction's operator reads.
-}
combining : Float -> Float -> Slots
combining soFar newcomer =
    { nothing | locals = Dict.fromList [ ( "#ra", soFar ), ( "#rb", newcomer ) ] }



-- KERNELS


{-| A kernel under way: what its expressions read, what it has emitted and
what it has fed back to itself and not yet taken (each latest first).
-}
type alias Running =
    { slots : Slots
    , emitted : List Token
    , waiting : List Token
    }


{-| The prologue first, once. Then each token, with everything it feeds
back, before the next: what is fed last is taken first. Then the flush.
-}
kernel : Kernel -> List Float -> List Token -> List Token
kernel definition params input =
    let
        start =
            reading params

        begun =
            { slots = { start | state = Array.fromList (List.map (expr start) definition.stateInit) }
            , emitted = []
            , waiting = []
            }
    in
    List.foldl (take definition.body) (block definition.prologue begun) input
        |> drain definition.body
        |> block definition.flush
        |> .emitted
        |> List.reverse


{-| A token of the stream taken, and after it all that it feeds back.
-}
take : List Statement -> Token -> Running -> Running
take body token running =
    drain body { running | waiting = token :: running.waiting }


drain : List Statement -> Running -> Running
drain body running =
    case running.waiting of
        [] ->
            running

        token :: rest ->
            drain body (block body (mapSlots (\slots -> { slots | input = token }) { running | waiting = rest }))


{-| Statements in order, their locals their own.
-}
block : List Statement -> Running -> Running
block statements running =
    List.foldl exec (mapSlots (\slots -> { slots | locals = Dict.empty }) running) statements


exec : Statement -> Running -> Running
exec statement running =
    let
        valueOf =
            expr running.slots
    in
    case statement of
        Let name expression ->
            setLocal name (valueOf expression) running

        Assign name expression ->
            setLocal name (valueOf expression) running

        SetState index expression ->
            mapSlots (\slots -> { slots | state = Array.set index (valueOf expression) slots.state }) running

        Emit values ->
            { running | emitted = List.map valueOf values :: running.emitted }

        Feed values ->
            { running | waiting = List.map valueOf values :: running.waiting }

        TailFeed values ->
            { running | waiting = List.map valueOf values :: running.waiting }

        If condition then_ else_ ->
            if valueOf condition /= 0 then
                List.foldl exec running then_

            else
                List.foldl exec running else_

        Forward _ ->
            -- a mid-stream ⇒ is compiled away before a kernel is done
            running


setLocal : String -> Float -> Running -> Running
setLocal name value running =
    mapSlots (\slots -> { slots | locals = Dict.insert name value slots.locals }) running


mapSlots : (Slots -> Slots) -> Running -> Running
mapSlots change running =
    { running | slots = change running.slots }



-- SCALARS


{-| What an expression may read.
-}
type alias Slots =
    { params : List Float
    , state : Array Float
    , input : Token
    , locals : Dict String Float
    }


nothing : Slots
nothing =
    { params = [], state = Array.empty, input = [], locals = Dict.empty }


reading : List Float -> Slots
reading params =
    { nothing | params = params }


expr : Slots -> ScalarExpr -> Float
expr slots expression =
    case expression of
        Const value ->
            value

        Param index ->
            slot index slots.params

        State index ->
            Maybe.withDefault nan (Array.get index slots.state)

        Input index ->
            slot index slots.input

        Local name ->
            Maybe.withDefault nan (Dict.get name slots.locals)

        Bin op a b ->
            (Scalar.binary op).apply (expr slots a) (expr slots b)

        Un op a ->
            (Scalar.unary op).apply (expr slots a)

        Select condition then_ else_ ->
            if expr slots condition /= 0 then
                expr slots then_

            else
                expr slots else_


nan : Float
nan =
    0 / 0


slot : Int -> List Float -> Float
slot index values =
    Maybe.withDefault nan (List.head (List.drop index values))

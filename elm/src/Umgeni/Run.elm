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
import Umgeni.Ir as Ir exposing (Kernel, Process(..), ScalarExpr(..), Stage(..), Stmt(..))


type alias Token =
    List Float


run : Ir.Module -> String -> List Float -> List Token -> Result String (List Token)
run program name params input =
    let
        processes =
            Dict.fromList (List.map (\p -> ( Ir.processName p, p )) program.processes)
    in
    process processes name params input



-- PIPELINES: each stage takes the stream the one before it left


type alias Processes =
    Dict String Process


process : Processes -> String -> List Float -> List Token -> Result String (List Token)
process processes name params input =
    case Dict.get name processes of
        Just (KernelProcess k) ->
            Ok (kernel k params input)

        Just (PipelineProcess p) ->
            stages processes params p.stages input

        Just (FusedProcess f) ->
            List.foldl (\r so -> Result.andThen (fusedRun processes params r) so) (Ok input) f.runs

        Nothing ->
            Err ("there is no process '" ++ name ++ "' to run")


{-| A run of a fused pipeline: its kernels are there to be run, with no
name to look up.
-}
fusedRun : Processes -> List Float -> Ir.Run -> List Token -> Result String (List Token)
fusedRun processes params r input =
    case r of
        Ir.Kernels list ->
            Ok (List.foldl (\st tokens -> kernel st.kernel (List.map (expr (reading params)) (List.concat st.args)) tokens) input list)

        Ir.Whole s ->
            stage processes params s input


stages : Processes -> List Float -> List Stage -> List Token -> Result String (List Token)
stages processes params list input =
    List.foldl (\s so -> Result.andThen (stage processes params s) so) (Ok input) list


stage : Processes -> List Float -> Stage -> List Token -> Result String (List Token)
stage processes params s input =
    case s of
        Named name args ->
            -- its arguments are worked out from the pipeline's own parameters
            process processes name (List.map (expr (reading params)) (List.concat args)) input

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
            Ok (reduced keys fields input)

        DupCat first second ->
            Result.map2 (++) (stages processes params first input) (stages processes params second input)

        DupZip first second ->
            Result.map2 (List.map2 (++)) (stages processes params first input) (stages processes params second input)


{-| By the keys, the first the major one; tokens with the same keys stay in
the order they came.
-}
sortedBy : List Int -> List Token -> List Token
sortedBy keys tokens =
    List.sortBy (keyOf keys) tokens


keyOf : List Int -> Token -> List Float
keyOf keys token =
    List.map (\k -> slot k token) keys


{-| Neighbours with the same keys made one token: each reduced field by its
operator (over #ra, what there is so far, and #rb, the newcomer's), the
other fields as the first token had them.
-}
reduced : List Int -> List ( Int, ScalarExpr ) -> List Token -> List Token
reduced keys fields tokens =
    let
        operators =
            Dict.fromList fields

        merged soFar newcomer =
            List.indexedMap
                (\i x ->
                    case Dict.get i operators of
                        Just op ->
                            expr { nothing | locals = Dict.fromList [ ( "#ra", x ), ( "#rb", slot i newcomer ) ] } op

                        Nothing ->
                            x
                )
                soFar

        step token ( current, done ) =
            case current of
                Nothing ->
                    ( Just token, done )

                Just soFar ->
                    if keyOf keys soFar == keyOf keys token then
                        ( Just (merged soFar token), done )

                    else
                        ( Just token, soFar :: done )
    in
    case List.foldl step ( Nothing, [] ) tokens of
        ( Just last, done ) ->
            List.reverse (last :: done)

        ( Nothing, _ ) ->
            []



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
kernel k params input =
    let
        start =
            reading params

        begun =
            { slots = { start | state = Array.fromList (List.map (expr start) k.stateInit) }
            , emitted = []
            , waiting = []
            }
    in
    List.foldl (\token r -> drain k.body { r | waiting = token :: r.waiting }) (block k.prologue begun) input
        |> drain k.body
        |> block k.flush
        |> .emitted
        |> List.reverse


drain : List Stmt -> Running -> Running
drain body r =
    case r.waiting of
        [] ->
            r

        token :: rest ->
            let
                slots =
                    r.slots
            in
            drain body (block body { r | waiting = rest, slots = { slots | input = token } })


{-| Statements in order, their locals their own.
-}
block : List Stmt -> Running -> Running
block stmts r =
    let
        slots =
            r.slots
    in
    List.foldl exec { r | slots = { slots | locals = Dict.empty } } stmts


exec : Stmt -> Running -> Running
exec stmt r =
    let
        slots =
            r.slots
    in
    case stmt of
        Let name e ->
            { r | slots = { slots | locals = Dict.insert name (expr slots e) slots.locals } }

        Assign name e ->
            { r | slots = { slots | locals = Dict.insert name (expr slots e) slots.locals } }

        SetState index e ->
            { r | slots = { slots | state = Array.set index (expr slots e) slots.state } }

        Emit values ->
            { r | emitted = List.map (expr slots) values :: r.emitted }

        Feed values ->
            { r | waiting = List.map (expr slots) values :: r.waiting }

        TailFeed values ->
            { r | waiting = List.map (expr slots) values :: r.waiting }

        If cond then_ else_ ->
            List.foldl exec
                r
                (if expr slots cond /= 0 then
                    then_

                 else
                    else_
                )

        Forward _ ->
            -- a mid-stream ⇒ is compiled away before a kernel is done
            r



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
expr slots e =
    case e of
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
            bin op (expr slots a) (expr slots b)

        Un op a ->
            un op (expr slots a)

        Select cond then_ else_ ->
            if expr slots cond /= 0 then
                expr slots then_

            else
                expr slots else_


bin : String -> Float -> Float -> Float
bin op a b =
    case op of
        "add" ->
            a + b

        "sub" ->
            a - b

        "mul" ->
            a * b

        "div" ->
            a / b

        "lt" ->
            truth (a < b)

        "le" ->
            truth (a <= b)

        "gt" ->
            truth (a > b)

        "ge" ->
            truth (a >= b)

        "eq" ->
            truth (a == b)

        "ne" ->
            truth (a /= b)

        "and" ->
            truth (a /= 0 && b /= 0)

        "or" ->
            truth (a /= 0 || b /= 0)

        _ ->
            nan


un : String -> Float -> Float
un op a =
    case op of
        "neg" ->
            -a

        "not" ->
            truth (a == 0)

        "sqrt" ->
            sqrt a

        "floor" ->
            toFloat (floor a)

        "ceil" ->
            toFloat (ceiling a)

        _ ->
            nan


truth : Bool -> Float
truth b =
    if b then
        1

    else
        0


nan : Float
nan =
    0 / 0


slot : Int -> List Float -> Float
slot index values =
    Maybe.withDefault nan (List.head (List.drop index values))

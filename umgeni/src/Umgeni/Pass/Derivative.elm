module Umgeni.Pass.Derivative exposing (derivative)

import Dict exposing (Dict)
import Set exposing (Set)
import Umgeni.Dual as Dual
import Umgeni.Ir as Ir exposing (Kernel, Module, Process(..), Refusal, ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Results as Results


{-| The library as its own derivative in so many directions, and the processes that have none.
-}
derivative : Int -> Module -> Result String { ir : Module, unsupported : List Refusal }
derivative directions library =
    let
        host =
            Set.fromList (List.map .name library.host)

        sorted taken =
            { processes = List.filterMap made taken, unsupported = List.filterMap refused taken }

        asLibrary derived =
            { ir = { library | processes = derived.processes, host = [] }, unsupported = derived.unsupported }
    in
    Results.traverse (process directions host) library.processes
        |> Result.map (\taken -> asLibrary (dropUnmade (sorted taken)))


{-| A process's derivative, or that it has none and why.
-}
type Taken
    = Has Process
    | HasNone Refusal


process : Int -> Set String -> Process -> Result String Taken
process directions host original =
    case original of
        KernelProcess alone ->
            Result.map (\derived -> Has (KernelProcess derived)) (kernel directions alone)

        PipelineProcess pipeline ->
            case stages directions host pipeline.stages of
                Ok derived ->
                    Ok (Has (PipelineProcess { pipeline | stages = derived }))

                Err reason ->
                    Ok (HasNone (noDerivative pipeline.name reason))

        FusedProcess fused ->
            Ok (HasNone (noDerivative fused.name "the derivative is taken before fusion"))


noDerivative : String -> String -> Refusal
noDerivative name reason =
    { name = name, reason = "no derivative: " ++ reason }


made : Taken -> Maybe Process
made taken =
    case taken of
        Has derived ->
            Just derived

        HasNone _ ->
            Nothing


refused : Taken -> Maybe Refusal
refused taken =
    case taken of
        Has _ ->
            Nothing

        HasNone refusal ->
            Just refusal


type alias Derived =
    { processes : List Process
    , unsupported : List Refusal
    }


{-| Without each pipeline that names a process with no derivative, until nothing more goes.
-}
dropUnmade : Derived -> Derived
dropUnmade { processes, unsupported } =
    let
        have =
            Set.fromList (List.map Ir.processName processes)

        gone =
            List.filterMap (missing have) processes
    in
    if List.isEmpty gone then
        { processes = processes, unsupported = unsupported }

    else
        dropUnmade
            { processes = List.filter (\one -> missing have one == Nothing) processes
            , unsupported = unsupported ++ gone
            }


{-| The refusal of a pipeline that names a process not among those there are.
-}
missing : Set String -> Process -> Maybe Refusal
missing have one =
    case one of
        PipelineProcess pipeline ->
            List.filter (\name -> not (Set.member name have)) (stageNames pipeline.stages)
                |> List.head
                |> Maybe.map (\name -> noDerivative pipeline.name ("it uses '" ++ name ++ "', which has none"))

        _ ->
            Nothing


stageNames : List Stage -> List String
stageNames =
    let
        names one =
            case one of
                Named name _ ->
                    [ name ]

                DupCat a b ->
                    stageNames a ++ stageNames b

                DupZip a b ->
                    stageNames a ++ stageNames b

                _ ->
                    []
    in
    List.concatMap names


stages : Int -> Set String -> List Stage -> Result String (List Stage)
stages directions host =
    Results.traverse (stage directions host)


stage : Int -> Set String -> Stage -> Result String Stage
stage directions host original =
    case original of
        Named name _ ->
            if Set.member name host then
                Err ("'" ++ name ++ "' is the host's, and nobody knows its derivative")

            else
                Ok original

        ReduceBy width keys fields ->
            if List.all (\( _, operator ) -> isSum operator) fields then
                Ok
                    (ReduceBy (width * (1 + directions))
                        keys
                        (List.concatMap (inCopy width fields) (List.range 0 directions))
                    )

            else
                Err "a ReduceBy by an operator other than + is not a reduction field by field"

        DupCat a b ->
            Result.map2 DupCat (stages directions host a) (stages directions host b)

        DupZip _ _ ->
            Err "DupZip joins two tokens end to end, which is not how a token carries its derivatives"

        _ ->
            Ok original


isSum : ScalarExpr -> Bool
isSum operator =
    case operator of
        Bin "add" (Local _) (Local _) ->
            True

        _ ->
            False


{-| A sum's fields in one copy of a token: copy 0 is the values, copy j direction j's derivatives.
-}
inCopy : Int -> List ( Int, ScalarExpr ) -> Int -> List ( Int, ScalarExpr )
inCopy width fields copy =
    List.map (\( index, operator ) -> ( copy * width + index, operator )) fields


{-| The kernel being rewritten: its widths as they were, and the locals assigned after they are bound.
-}
type alias Taking =
    { directions : Int
    , name : String
    , inputWidth : Int
    , stateWidth : Int
    , written : Set String
    }


kernel : Int -> Kernel -> Result String Kernel
kernel directions original =
    let
        everyStatement =
            Ir.allStatements (original.prologue ++ original.body ++ original.flush)

        taking =
            { directions = directions
            , name = original.name
            , inputWidth = original.inputWidth
            , stateWidth = List.length original.stateInit
            , written = Set.fromList (List.filterMap assigned everyStatement)
            }

        derived stateInit prologue body flush =
            { original
                | inputWidth = original.inputWidth * (1 + directions)
                , outputWidth = original.outputWidth * (1 + directions)
                , stateInit = stateInit
                , prologue = prologue
                , body = body
                , flush = flush
            }
    in
    Result.map4 derived
        (wide taking Dict.empty original.stateInit)
        (block taking Dict.empty original.prologue)
        (block taking Dict.empty original.body)
        (block taking Dict.empty original.flush)


assigned : Statement -> Maybe String
assigned aStatement =
    case aStatement of
        Assign name _ ->
            Just name

        _ ->
            Nothing


type alias Bound =
    Dict String Dual


block : Taking -> Bound -> List Statement -> Result String (List Statement)
block taking outer statements =
    Results.fold (next taking) { latestFirst = [], bound = outer } statements
        |> Result.map (\written -> List.reverse written.latestFirst)


type alias Written =
    { latestFirst : List Statement
    , bound : Bound
    }


next : Taking -> Statement -> Written -> Result String Written
next taking original soFar =
    statement taking soFar.bound original
        |> Result.map (\( new, bound ) -> { latestFirst = List.reverse new ++ soFar.latestFirst, bound = bound })


statement : Taking -> Bound -> Statement -> Result String ( List Statement, Bound )
statement taking bound original =
    let
        unchanged new =
            ( new, bound )

        derivativesThenValue assignAlong assign value =
            dual taking bound value
                |> Result.map (\x -> unchanged (List.indexedMap assignAlong x.derivatives ++ [ assign x.value ]))
    in
    case original of
        Let name value ->
            Result.map (bind taking bound name) (dual taking bound value)

        Assign name value ->
            derivativesThenValue (\j -> Assign (moving name j)) (Assign name) value

        SetState index value ->
            derivativesThenValue (\j -> SetState (movingSlot taking index j)) (SetState index) value

        Emit values ->
            wide taking bound values |> Result.map (\token -> unchanged [ Emit token ])

        Feed values ->
            wide taking bound values |> Result.map (\token -> unchanged [ Feed token ])

        TailFeed values ->
            wide taking bound values |> Result.map (\token -> unchanged [ TailFeed token ])

        If condition then_ else_ ->
            Result.map2 (\thens elses -> unchanged [ If condition thens elses ])
                (block taking bound then_)
                (block taking bound else_)

        Forward _ ->
            Ok (unchanged [ original ])


{-| `let x = e`: the value, then a `let` for each derivative that moves, and what is bound after.
-}
bind : Taking -> Bound -> String -> Dual -> ( List Statement, Bound )
bind taking bound name x =
    let
        stands dx =
            isZero dx && not (Set.member name taking.written)

        directions =
            List.indexedMap (\j dx -> { local = moving name j, moves = not (stands dx), by = dx }) x.derivatives

        derivativeAlong direction =
            if direction.moves then
                Local direction.local

            else
                zero
    in
    ( Let name x.value :: List.map (\direction -> Let direction.local direction.by) (List.filter .moves directions)
    , Dict.insert name { value = Local name, derivatives = List.map derivativeAlong directions } bound
    )


{-| The local that holds how `name` moves along direction j.
-}
moving : String -> Int -> String
moving name j =
    name ++ "#d" ++ String.fromInt j


movingSlot : Taking -> Int -> Int -> Int
movingSlot taking index j =
    (j + 1) * taking.stateWidth + index


{-| Scalars as a token, or state, holds them: the values, then each direction's derivatives.
-}
wide : Taking -> Bound -> List ScalarExpr -> Result String (List ScalarExpr)
wide taking bound values =
    Results.traverse (dual taking bound) values
        |> Result.map (\duals -> List.map .value duals ++ List.concat (byDirection taking.directions duals))


byDirection : Int -> List Dual -> List (List ScalarExpr)
byDirection directions duals =
    List.foldr (\x rest -> List.map2 (::) x.derivatives rest) (List.repeat directions []) duals


dual : Taking -> Bound -> ScalarExpr -> Result String Dual
dual taking bound expression =
    let
        copies slot width index =
            { value = expression, derivatives = List.map (\copy -> slot (copy * width + index)) (List.range 1 taking.directions) }

        unbound name =
            "derivative of '" ++ taking.name ++ "': '" ++ name ++ "' is read before it is bound"
    in
    case expression of
        Const _ ->
            Ok (still taking.directions expression)

        Param _ ->
            Ok (still taking.directions expression)

        Input index ->
            Ok (copies Input taking.inputWidth index)

        State index ->
            Ok (copies State taking.stateWidth index)

        Local name ->
            Result.fromMaybe (unbound name) (Dict.get name bound)

        Bin op a b ->
            Result.map2 ((rules taking.directions).bin op) (dual taking bound a) (dual taking bound b)

        Un op a ->
            Result.map ((rules taking.directions).un op) (dual taking bound a)

        Select condition then_ else_ ->
            Result.map3 (rules taking.directions).select (dual taking bound condition) (dual taking bound then_) (dual taking bound else_)


{-| An expression and how far it moves along each direction: more expressions.
-}
type alias Dual =
    Dual.Dual ScalarExpr


rules : Int -> Dual.Arithmetic ScalarExpr
rules directions =
    Dual.arithmetic directions expressions


{-| What does not move: a constant, a parameter.
-}
still : Int -> ScalarExpr -> Dual
still directions value =
    Dual.still directions expressions value


expressions : Dual.Base ScalarExpr
expressions =
    { num = Const
    , bin = Bin
    , un = Un
    , select = Select
    , zero = isZero
    }


zero : ScalarExpr
zero =
    Const 0


isZero : ScalarExpr -> Bool
isZero expression =
    case expression of
        Const value ->
            value == 0

        _ ->
            False

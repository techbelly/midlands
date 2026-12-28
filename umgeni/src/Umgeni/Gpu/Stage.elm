module Umgeni.Gpu.Stage exposing (Settings, Stages, stages)

import Umgeni.CLike.Statements exposing (Slots)
import Umgeni.Gpu.Sink exposing (Sink)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (Access(..), FusedStage, Kernel, ScalarExpr(..), Statement(..))
import Umgeni.Lists exposing (Position, when)
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Results as Results


{-| `pipeline` names it in a refusal; `cap` is how many waiting tokens a thread's list holds.
-}
type alias Settings =
    { pipeline : String
    , cap : Int
    , sink : Sink
    }


{-| A pass's stages, as the pieces of a shader.
-}
type alias Stages =
    { declarations : List String
    , functions : List String
    , atStart : List String
    , atEnd : List String
    , overflows : Bool
    }


{-| A pass's stages, for tokens `width` wide; `majorKey` is the slot a grid's major key comes in by.
-}
stages : Settings -> Int -> Maybe Int -> List FusedStage -> Result String Stages
stages settings width majorKey list =
    if List.isEmpty list then
        Ok (straightToSink settings width)

    else
        Results.fold (admitNext settings (List.length list)) { majorKey = majorKey, stages = [] } list
            |> Result.map (\admitted -> together admitted.stages)


straightToSink : Settings -> Int -> Stages
straightToSink settings width =
    { declarations = []
    , functions = [ "fn st0(" ++ floats (arguments width) ++ ") {\n" ++ settings.sink.emit "  " (arguments width) ++ "\n}" ]
    , atStart = []
    , atEnd = []
    , overflows = False
    }


type alias Admitted =
    { majorKey : Maybe Int
    , stages : List Written
    }


admitNext : Settings -> Int -> FusedStage -> Admitted -> Result String Admitted
admitNext settings count stage soFar =
    let
        number =
            List.length soFar.stages

        next =
            stageAt settings { number = number, isLast = number + 1 == count } stage
                |> Result.map (written settings)
    in
    Result.map2
        (\keyAfter one -> { majorKey = keyAfter, stages = soFar.stages ++ [ one ] })
        (admit settings.pipeline soFar.majorKey stage.kernel)
        next


together : List Written -> Stages
together made =
    let
        flushes =
            List.filterMap .flush made
    in
    { declarations = List.concatMap .declarations made
    , functions = List.reverse (List.map .function made) ++ List.map .function flushes
    , atStart = List.concatMap .atStart made
    , atEnd = List.map (\one -> "  " ++ one.call) flushes
    , overflows = List.any .overflows made
    }


{-| The slot the major key leaves a kernel by, having come in by `majorKey`, or why it cannot run so.
-}
admit : String -> Maybe Int -> Kernel -> Result String (Maybe Int)
admit pipeline majorKey kernel =
    let
        refusal why =
            "'" ++ kernel.name ++ "' in '" ++ pipeline ++ "': " ++ why

        admitted =
            case majorKey of
                Nothing ->
                    withAToken kernel

                Just key ->
                    withASegment key kernel
    in
    if not (List.isEmpty kernel.prologue) then
        Err (refusal "a prologue runs once per stream, which has no parallel lowering")

    else
        Result.mapError refusal admitted


withAToken : Kernel -> Result String (Maybe Int)
withAToken kernel =
    if not (List.isEmpty kernel.flush) then
        Err "a flush body runs once per stream; it needs a segment (GroupBy → ReduceBy before it)"

    else if keepsState kernel then
        Err
            ("carries state across tokens; "
                ++ "it needs a declared scan or window over a grouped stream (GroupBy → ReduceBy before it)"
            )

    else
        Ok Nothing


withASegment : Int -> Kernel -> Result String (Maybe Int)
withASegment majorKey kernel =
    let
        byMajorKey declared otherwise =
            if declared == majorKey then
                Ok (Ir.carried kernel majorKey)

            else
                Err otherwise
    in
    if not (keepsState kernel) then
        Ok (Ir.carried kernel majorKey)

    else
        case kernel.access of
            Nothing ->
                Err "carries state across tokens without declaring a scan or window by the grid's major key"

            Just (Scan scan) ->
                case scan.keys of
                    [ key ] ->
                        byMajorKey key "scans by a field that is not the grid's major key"

                    _ ->
                        Err "scans by several fields together, where a thread has one segment, by the grid's major key"

            Just (Window Nothing) ->
                Err "the window must declare its segment ('∷ … by @key') to run one segment per thread"

            Just (Window (Just key)) ->
                byMajorKey key "windows by a field that is not the grid's major key carried through the stages before it"


keepsState : Kernel -> Bool
keepsState kernel =
    let
        isSetState statement =
            case statement of
                SetState _ _ ->
                    True

                _ ->
                    False
    in
    List.any isSetState (Ir.allStatements (kernel.body ++ kernel.flush))


type alias PassStage =
    { kernel : Kernel
    , number : String
    , looping : Looping
    , slots : Slots
    , hasFlush : Bool
    }


stageAt : Settings -> Position -> FusedStage -> Result String PassStage
stageAt settings position stage =
    let
        looping =
            Tail.looping stage.kernel.body

        numbered given hasFlush =
            { kernel = stage.kernel
            , number = String.fromInt position.number
            , looping = looping
            , slots = stageSlots settings position looping stage given
            , hasFlush = hasFlush
            }
    in
    Result.map2 numbered (parameters stage) (flushable stage.kernel)


type alias Written =
    { declarations : List String
    , atStart : List String
    , function : String
    , flush : Maybe { call : String, function : String }
    , overflows : Bool
    }


written : Settings -> PassStage -> Written
written settings stage =
    { declarations = declarations settings stage
    , atStart = atStart stage
    , function = function settings stage
    , flush = flush stage
    , overflows = stage.looping == Worklist
    }


declarations : Settings -> PassStage -> List String
declarations settings stage =
    ("var<private> S" ++ stage.number ++ " : array<f32, " ++ String.fromInt (max 1 (List.length stage.kernel.stateInit)) ++ ">;")
        :: when (stage.looping == Worklist)
            [ "var<private> F" ++ stage.number ++ " : array<f32, " ++ String.fromInt (settings.cap * stage.kernel.inputWidth) ++ ">;"
            , "var<private> sp" ++ stage.number ++ " : u32;"
            ]


atStart : PassStage -> List String
atStart stage =
    let
        starts i initial =
            "  " ++ stage.slots.state i ++ " = " ++ Wgsl.expression stage.slots initial ++ ";"
    in
    List.indexedMap starts stage.kernel.stateInit
        ++ when (stage.looping == Worklist) [ "  sp" ++ stage.number ++ " = 0u;" ]


flush : PassStage -> Maybe { call : String, function : String }
flush stage =
    if stage.hasFlush then
        Just
            { call = "fl" ++ stage.number ++ "();"
            , function = "fn fl" ++ stage.number ++ "() {\n" ++ Wgsl.statements stage.slots "  " stage.kernel.flush ++ "\n}"
            }

    else
        Nothing


{-| What the pipeline gives the stage for its parameters, each as WGSL over the pipeline's own (`P`).
-}
parameters : FusedStage -> Result String (List String)
parameters stage =
    let
        overPipelines argument =
            Wgsl.overParams (\i -> "P[" ++ String.fromInt i ++ "u]") argument
                |> Result.mapError noMeaning
    in
    Results.traverse overPipelines (List.concat stage.args)


{-| Whether the kernel has a flush; one that reads the token is refused.
-}
flushable : Kernel -> Result String Bool
flushable kernel =
    let
        readsToken =
            List.concatMap Ir.statementExprs (Ir.allStatements kernel.flush)
                |> List.concatMap Ir.allNodes
                |> List.any isInput
    in
    if readsToken then
        Err (noMeaning "input in a flush body")

    else
        Ok (not (List.isEmpty kernel.flush))


isInput : ScalarExpr -> Bool
isInput scalar =
    case scalar of
        Input _ ->
            True

        _ ->
            False


noMeaning : String -> String
noMeaning what =
    what ++ " has no meaning here"


stageSlots : Settings -> Position -> Looping -> FusedStage -> List String -> Slots
stageSlots settings position looping stage given =
    let
        number =
            String.fromInt position.number

        input i =
            if looping == Straight then
                "a" ++ String.fromInt i

            else
                "T" ++ number ++ "[" ++ String.fromInt i ++ "u]"

        emit indent values =
            if position.isLast then
                settings.sink.emit indent values

            else
                indent ++ "st" ++ String.fromInt (position.number + 1) ++ "(" ++ String.join ", " values ++ ");"
    in
    { param = Wgsl.nth given
    , state = \i -> "S" ++ number ++ "[" ++ String.fromInt i ++ "]"
    , input = input
    , local = Wgsl.local
    , emit = emit
    , feed = wait { number = number, width = stage.kernel.inputWidth, cap = settings.cap }
    , tailFeed = goRound number
    }


function : Settings -> PassStage -> String
function settings stage =
    case stage.looping of
        Straight ->
            straight stage

        Loop ->
            loop stage

        Worklist ->
            worklist settings stage


straight : PassStage -> String
straight stage =
    ("fn st" ++ stage.number ++ "(" ++ floats (arguments stage.kernel.inputWidth) ++ ") {\n")
        ++ Wgsl.statements stage.slots "  " stage.kernel.body
        ++ "\n}"


loop : PassStage -> String
loop stage =
    let
        intoToken i argument =
            "  T" ++ stage.number ++ "[" ++ String.fromInt i ++ "] = " ++ argument ++ ";"
    in
    turning stage
        { before = tokenDeclared stage :: List.indexedMap intoToken (arguments stage.kernel.inputWidth)
        , eachTurn = []
        , after = [ "    break;" ]
        }


worklist : Settings -> PassStage -> String
worklist settings stage =
    let
        number =
            stage.number

        width =
            String.fromInt stage.kernel.inputWidth
    in
    turning stage
        { before =
            [ wait { number = number, width = stage.kernel.inputWidth, cap = settings.cap } "  " (arguments stage.kernel.inputWidth)
            , tokenDeclared stage
            ]
        , eachTurn =
            [ "    if (!again) {"
            , "      if (sp" ++ number ++ " == 0u) { break; }"
            , "      sp" ++ number ++ " -= 1u;"
            , ("      for (var k = 0u; k < " ++ width ++ "u; k += 1u) ")
                ++ ("{ T" ++ number ++ "[k] = F" ++ number ++ "[sp" ++ number ++ " * " ++ width ++ "u + k]; }")
            , "    }"
            , "    again = false;"
            ]
        , after = []
        }


tokenDeclared : PassStage -> String
tokenDeclared stage =
    "  var T" ++ stage.number ++ " : array<f32, " ++ String.fromInt stage.kernel.inputWidth ++ ">;"


{-| A stage's function with its body in a loop, which gives up past a million turns.
-}
turning : PassStage -> { before : List String, eachTurn : List String, after : List String } -> String
turning stage parts =
    String.join "\n"
        (List.concat
            [ [ "fn st" ++ stage.number ++ "(" ++ floats (arguments stage.kernel.inputWidth) ++ ") {" ]
            , parts.before
            , [ "  var again = false;"
              , "  var guard = 0u;"
              , "  loop {"
              , "    if (guard > 1000000u) { break; }"
              , "    guard += 1u;"
              ]
            , parts.eachTurn
            , [ Wgsl.statements stage.slots "    " stage.kernel.body ]
            , parts.after
            , [ "  }"
              , "}"
              ]
            ]
        )


{-| `<<`: the token onto a stage's list of `cap` tokens; a full list sets OVERFLOW and loses the token.
-}
wait : { number : String, width : Int, cap : Int } -> String -> List String -> String
wait { number, width, cap } indent values =
    let
        slot i =
            "F" ++ number ++ "[sp" ++ number ++ " * " ++ String.fromInt width ++ "u + " ++ String.fromInt i ++ "u]"
    in
    String.join "\n"
        (List.concat
            [ [ indent ++ "if (sp" ++ number ++ " < " ++ String.fromInt cap ++ "u) {" ]
            , List.indexedMap (\i value -> indent ++ "  " ++ slot i ++ " = " ++ value ++ ";") values
            , [ indent ++ "  sp" ++ number ++ " += 1u;"
              , indent ++ "} else {"
              , indent ++ "  atomicStore(&OVERFLOW, 1u);"
              , indent ++ "}"
              ]
            ]
        )


{-| A tail feed: the values become the stage's token and its loop goes round again.
-}
goRound : String -> String -> List String -> String
goRound number indent values =
    let
        workedOut i value =
            indent ++ "  let next" ++ String.fromInt i ++ " = " ++ value ++ ";"

        putInToken i _ =
            indent ++ "  T" ++ number ++ "[" ++ String.fromInt i ++ "] = next" ++ String.fromInt i ++ ";"
    in
    String.join "\n"
        (List.concat
            [ [ indent ++ "{" ]
            , List.indexedMap workedOut values
            , List.indexedMap putInToken values
            , [ indent ++ "  again = true;"
              , indent ++ "  continue;"
              , indent ++ "}"
              ]
            ]
        )


{-| A token's numbers as a function takes them: a0, a1, …
-}
arguments : Int -> List String
arguments width =
    List.map (\i -> "a" ++ String.fromInt i) (List.range 0 (width - 1))


floats : List String -> String
floats names =
    String.join ", " (List.map (\name -> name ++ " : f32") names)

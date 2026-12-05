module Umgeni.Gpu.Stage exposing (Settings, Stages, stages)

{-| The kernels of one pass, as WGSL functions.

They are fused as the JavaScript back end fuses them. Stage j is a function
of its token's numbers, `stj(a0, a1, …)`, and where the Nile says `>>` it
calls `st(j+1)` with the numbers; the last stage's `>>` is the sink's.

Every thread runs the whole chain by itself, so what a kernel keeps is the
thread's own: its state `Sj`, and, if it feeds itself (`<<`), a list `Fj` of
the tokens waiting, with `spj` the number of them. WGSL has no recursion
and no growing arrays, so the list has a fixed size and the kernel's body
runs in a loop until the list is empty. A list that is full sets the
`OVERFLOW` word and drops the token; a loop that will not end is stopped
after a million turns. Neither can hang the GPU.

Not every kernel can run this way, and `admit` says which cannot and why.

-}

import Umgeni.CLike.Statements exposing (Slots)
import Umgeni.Gpu.Sink exposing (Sink)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (Access(..), FusedStage, Kernel, ScalarExpr(..), Statement(..))
import Umgeni.Lists exposing (Position, when)
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Results as Results


type alias Settings =
    { pipeline : String -- its name, for a refusal to say
    , cap : Int -- how many waiting tokens a thread's list holds
    , sink : Sink -- where the last stage's `>>` goes
    }


{-| A pass's stages, as the pieces of a shader.
-}
type alias Stages =
    { declarations : List String -- at the top: each stage's state, and its list if it has one
    , functions : List String -- the stages and then the flushes, each after what it calls
    , atStart : List String -- for a thread's start: state set, lists emptied
    , atEnd : List String -- for a segment's end: the flushes, in order
    , overflows : Bool -- some stage has a list, which can be full
    }


{-| The stages of a pass whose tokens are `width` numbers wide. In a pass
over a grid's segments `majorKey` is the slot the grid's major key comes
in by; it is followed from stage to stage, since a kernel that keeps state
must keep it by that key.
-}
stages : Settings -> Int -> Maybe Int -> List FusedStage -> Result String Stages
stages settings width majorKey list =
    if List.isEmpty list then
        Ok (straightToSink settings width)

    else
        Results.fold (admitNext settings (List.length list)) { majorKey = majorKey, stages = [] } list
            |> Result.map (\admitted -> together admitted.stages)


{-| With no kernels, nothing stands between the tokens and the sink.
-}
straightToSink : Settings -> Int -> Stages
straightToSink settings width =
    { declarations = []
    , functions = [ "fn st0(" ++ floats (arguments width) ++ ") {\n" ++ settings.sink.emit "  " (arguments width) ++ "\n}" ]
    , atStart = []
    , atEnd = []
    , overflows = False
    }


{-| The stages written so far, and the slot the major key leaves the last
of them by.
-}
type alias Admitted =
    { majorKey : Maybe Int
    , stages : List Written
    }


{-| The next stage of so many: admitted, with the major key where it has
got to, and written.
-}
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


{-| WGSL wants a function written before any that calls it. A stage calls
the next, so the stages go last first; a flush calls the stage after its
own, so the flushes go after them all.
-}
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



-- WHICH KERNELS CAN RUN A THREAD TO A TOKEN, OR TO A SEGMENT


{-| What a kernel must be to run this way, or the refusal that names what
it is not.

A prologue runs once for a stream, and here there is no once. A flush runs
at the end of a stream, and so needs a segment to be the end of. A kernel
that carries state from token to token needs the tokens in order, which
only a segment gives; and then it must have declared a scan or a window by
the grid's major key, which is what says the segments do not need one
another.

`majorKey` is the slot the major key comes into this kernel by (none, in a
pass over tokens); the answer is the slot it leaves by, for the next stage.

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


{-| A thread that has one token has no end of a stream and no token
before.
-}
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


{-| A thread that has a segment has its tokens in order. A kernel may keep
state over them if it has declared that it keeps it by the major key.
-}
withASegment : Int -> Kernel -> Result String (Maybe Int)
withASegment majorKey kernel =
    let
        byMajorKey declared otherwise =
            if declared == majorKey then
                Ok (carried kernel majorKey)

            else
                Err otherwise
    in
    if not (keepsState kernel) then
        Ok (carried kernel majorKey)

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


{-| The output slot that is the input slot `key`, untouched, in every `>>`
of the body: where the key is to be found by the next stage. None, if no
slot is.
-}
carried : Kernel -> Int -> Maybe Int
carried kernel key =
    let
        emitted statement =
            case statement of
                Emit values ->
                    Just values

                _ ->
                    Nothing

        emits =
            List.filterMap emitted (Ir.allStatements kernel.body)

        isKey slot values =
            List.head (List.drop slot values) == Just (Input key)
    in
    if List.isEmpty emits then
        Nothing

    else
        List.filter (\slot -> List.all (isKey slot) emits) (List.range 0 (kernel.outputWidth - 1))
            |> List.head



-- ONE STAGE


{-| A stage with what writing it needs worked out once: its number as its
names carry it (`S0`, `st0`, `F0`), how its body loops, and its slots.
-}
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


{-| A stage as the pieces of a shader.
-}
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


{-| A stage's state, and its list if it has tokens waiting:

    var<private> S0 : array<f32, 2>;
    var<private> F0 : array<f32, 512>;
    var<private> sp0 : u32;

-}
declarations : Settings -> PassStage -> List String
declarations settings stage =
    ("var<private> S" ++ stage.number ++ " : array<f32, " ++ String.fromInt (max 1 (List.length stage.kernel.stateInit)) ++ ">;")
        :: when (stage.looping == Worklist)
            [ "var<private> F" ++ stage.number ++ " : array<f32, " ++ String.fromInt (settings.cap * stage.kernel.inputWidth) ++ ">;"
            , "var<private> sp" ++ stage.number ++ " : u32;"
            ]


{-| What a thread does for a stage before anything else: its state as it
starts, and its list empty.

    S0[0] = P[1u];
    S0[1] = 0.0;
    sp0 = 0u;

-}
atStart : PassStage -> List String
atStart stage =
    let
        starts i initial =
            "  " ++ stage.slots.state i ++ " = " ++ Wgsl.expression stage.slots initial ++ ";"
    in
    List.indexedMap starts stage.kernel.stateInit
        ++ when (stage.looping == Worklist) [ "  sp" ++ stage.number ++ " = 0u;" ]


{-| A stage's flush, if it has one, and the call of it:

    fn fl0() {
      …the flush
    }

-}
flush : PassStage -> Maybe { call : String, function : String }
flush stage =
    if stage.hasFlush then
        Just
            { call = "fl" ++ stage.number ++ "();"
            , function = "fn fl" ++ stage.number ++ "() {\n" ++ Wgsl.statements stage.slots "  " stage.kernel.flush ++ "\n}"
            }

    else
        Nothing


{-| What the pipeline gives the stage for its parameters, each as WGSL
over the pipeline's own (`P`). They are worked out before any token, so
they may read nothing else.
-}
parameters : FusedStage -> Result String (List String)
parameters stage =
    let
        overPipelines argument =
            Wgsl.overParams (\i -> "P[" ++ String.fromInt i ++ "u]") argument
                |> Result.mapError noMeaning
    in
    Results.traverse overPipelines (List.concat stage.args)


{-| Whether the kernel has a flush; one that reads the token is refused,
since at the end of a segment there is none.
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


{-| How a stage's slots are spelled, and what its `>>` and `<<` come to. A
stage that feeds reads its token from `Tj`, which a tail feed overwrites;
one that does not reads its arguments. `>>` calls the next stage, or is
the sink's from the last. Its parameters are what the pipeline gave it.
-}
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


{-| The stage's function for a token, as its body loops (Umgeni.Pass.Tail
says what the ways are).
-}
function : Settings -> PassStage -> String
function settings stage =
    case stage.looping of
        Straight ->
            straight stage

        Loop ->
            loop stage

        Worklist ->
            worklist settings stage


{-| A body that never feeds reads the token from its arguments:

    fn st1(a0 : f32, a1 : f32) {
      …the body
    }

-}
straight : PassStage -> String
straight stage =
    ("fn st" ++ stage.number ++ "(" ++ floats (arguments stage.kernel.inputWidth) ++ ") {\n")
        ++ Wgsl.statements stage.slots "  " stage.kernel.body
        ++ "\n}"


{-| A body whose every feed is a tail feed. The token goes into `T0`; a
tail feed writes the next token over it and goes round, and without one
the body is done.

    fn st0(a0 : f32, a1 : f32) {
      var T0 : array<f32, 2>;
      T0[0] = a0;
      T0[1] = a1;
      …the loop, with the body and then
        break;
    }

-}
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


{-| A body with a feed that something follows. The token goes onto the
list; each turn takes the next off into `T0`, unless the turn before ended
in a tail feed, which left it there.

    fn st0(a0 : f32, a1 : f32) {
      …a0 and a1 onto the list F0
      var T0 : array<f32, 2>;
      …the loop, each turn starting
        if (!again) {
          if (sp0 == 0u) { break; }
          sp0 -= 1u;
          for (var k = 0u; k < 2u; k += 1u) { T0[k] = F0[sp0 * 2u + k]; }
        }
        again = false;
      and then the body
    }

-}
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


{-| A stage whose body runs in a loop. The loop counts its turns and gives
up past a million: a kernel that feeds without end must not hang the GPU.

    fn st0(a0 : f32, a1 : f32) {
      …what comes before the loop
      var again = false;
      var guard = 0u;
      loop {
        if (guard > 1000000u) { break; }
        guard += 1u;
        …what starts each turn
        …the body
        …what comes after it
      }
    }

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


{-| `<<`: the token onto a stage's list of `cap` tokens, each `width` wide.
A full list sets OVERFLOW and the token is lost.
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


{-| A tail feed: the new token is the next turn's. Its values are worked
out first, since they read the old token, and then put in T. `again` tells
a loop with a list not to take a token off it this turn.

The values wait in `next0`, `next1`, … and not `f0`, `f1`, …: `f16` and
`f32` are WGSL's own words, and a token can have that many fields.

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



-- HELPERS


{-| A token's numbers as a function takes them: a0, a1, …
-}
arguments : Int -> List String
arguments width =
    List.map (\i -> "a" ++ String.fromInt i) (List.range 0 (width - 1))


{-| Names as a function's parameters, each a float.
-}
floats : List String -> String
floats names =
    String.join ", " (List.map (\name -> name ++ " : f32") names)

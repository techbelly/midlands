module Umgeni.Js exposing (Options, generate)

{-| JavaScript: the IR written out as source a person can read.

What is made is one function, `(rt) => { … return R; }`, from the runtime
to a record of the library's processes by name. Each process there is a
function from its parameters (so many numbers) to something that takes
tokens: `push(token)`, `end()`, and `setEmit` to say where its output goes.

A run of kernels becomes one such thing. Each kernel in it is a function
of its token's numbers, `st0(a0, a1, …)`, and where the Nile says `>>` it
calls the next kernel's function with the numbers, or `EMIT` from the last.
So nothing is put in an array between two kernels of a run.

A kernel that feeds itself (`<<`) keeps the tokens waiting on a list, last
in first out, and works until the list is empty: recursion in the Nile is
a loop here, as deep as memory and not as the JavaScript stack. A tail feed
(Umgeni.Pass.Tail) is the loop going round again.

An example. This Nile, a span spread into its pixels and each scaled,

    Expand : Span >> Point
        ∀ (x, y, c, l)
            if l > 0
                >> (x, y, c)
                << (x + 1, y, c, l - 1)

    Scale (k : Real) : Point >> Point
        ∀ (x, y, c)
            >> (x, y, c × k)

    Pixels (k : Real) : Span >> Point
        ⇒ Expand → Scale (k)

becomes this (`P` is the pipeline's parameters; stage 0's `<<` is a tail
feed, so it sets the token's locals and goes round):

    R["Pixels"] = (P = []) => rt.memoPipeline(M2, P, [
        () => (() => { // run: Expand → Scale
      let EMIT = (t) => {};
      const S0 = new Float64Array(0);
      function st0(a0, a1, a2, a3) {
        let i0_0 = a0, i0_1 = a1, i0_2 = a2, i0_3 = a3;
        for (;;) {
          if ((i0_3 > 0)) {
            st1(i0_0, i0_1, i0_2);
            { const n0 = (i0_0 + 1); … i0_0 = n0; … continue; }
          }
          return;
        }
      }
      const S1 = new Float64Array(0);
      function st1(a0, a1, a2) {
        EMIT([a0, a1, (a2 * P[0])]);
      }
      return {
        push(t) { st0(t[0], t[1], t[2], t[3]); },
        end() {  },
        setEmit(e) { EMIT = e; },
      };
    })(),
      ], [false], [[0]]);

The names, for stage j: `Sj` its state, `stj` its body, `aN` its token's
numbers as arguments and `ij_N` the same as locals it may overwrite, `qj`
the list of tokens waiting, `runj` the loop that empties it, `sdj` its
prologue and `flj` its flush.

`rt` is the runtime the code runs on (the JavaScript in the runtime
directory): it joins runs into pipelines, supplies the stages that need a
whole stream (`rt.sortBy` and the rest), and keeps work between runs. That
last is `rt.memoPipeline`: every process is wrapped in it, with its parts,
which of them hold a whole stream, and the parameters each part reads, so
that a second run over the same tokens starts from the last part that
nothing has changed for.

With WebAssembly asked for, what Umgeni.Wasm takes is a module's bytes in
the source and the rest is JavaScript as before.

-}

import Json.Encode as E
import Set
import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.CLike.Statements as Statements exposing (Slots)
import Umgeni.Ir as Ir exposing (Fused, FusedStage, Kernel, Module, Process(..), Run(..), ScalarExpr(..), Stage(..), Stmt(..))
import Umgeni.Lists exposing (lines, mapThrough, when)
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Wasm as Wasm


type alias Options =
    { wasm : Bool -- WebAssembly where it can be, JavaScript for the rest
    , boolCond : Bool -- a condition as `a < b`, not by way of 1 and 0
    , countOps : Bool -- count the IR operations done as the code runs
    }


generate : Options -> Module -> Result String String
generate options library =
    List.foldl (\process so -> Result.andThen (define options process) so) (Ok nothingWritten) library.processes
        |> Result.map (wholeLibrary options library)


{-| The function from the runtime to the library's processes. Before the
processes' definitions go what they need: a place for each process the host
supplies, the WebAssembly modules, and the places where output is kept.
After them, what lets a host pass parameters by name and read tokens by
field.
-}
wholeLibrary : Options -> Module -> Written -> String
wholeLibrary options library written =
    String.join "\n"
        (List.concat
            [ [ "(rt) => {"
              , "const R = Object.create(null);"
              ]
            , List.map (\host -> "R[" ++ quote host.name ++ "] = rt.hostProcess(R, " ++ quote host.name ++ ");") library.host
            , written.wasmModules
            , written.memos
            , when options.countOps [ "let OPS = 0;" ]
            , written.definitions
            , [ "rt.nameParams(R, " ++ E.encode 0 (signatures library) ++ ");"
              , "rt.describeTypes(R, " ++ E.encode 0 (types library) ++ ");"
              ]
            , when options.countOps [ "rt.describeOps(R, () => OPS);" ]
            , [ "return R;"
              , "}"
              ]
            ]
        )


{-| What has been written so far: the WebAssembly modules, the places
where output is kept between runs, and the processes' definitions.
-}
type alias Written =
    { wasmModules : List String
    , memos : List String
    , definitions : List String
    }


nothingWritten : Written
nothingWritten =
    { wasmModules = [], memos = [], definitions = [] }


define : Options -> Process -> Written -> Result String Written
define options process written =
    case process of
        KernelProcess kernel ->
            -- a kernel by itself is a run of one, its arguments its own parameters
            let
                params =
                    List.range 0 (kernel.paramWidth - 1)

                alone =
                    { name = kernel.name, kernel = kernel, args = [ List.map Param params ] }
            in
            Ok (kept kernel.name [ { code = run options [ alone ], holdsStream = False, reads = params } ] written)

        PipelineProcess p ->
            Ok { written | definitions = written.definitions ++ [ "R[" ++ quote p.name ++ "] = (P = []) => " ++ pipeline options p.stages ++ ";" ] }

        FusedProcess fused ->
            if options.wasm && List.all Wasm.inWasm fused.runs then
                oneWasmModule fused written

            else
                let
                    ( parts, after ) =
                        mapThrough (part options fused.paramWidth) fused.runs written
                in
                Ok (kept fused.name parts after)


{-| A part of a process, as the runtime is told of it: the JavaScript that
makes it; whether the stream is whole again after it, so that a later run
over the same tokens can start from there; and the parameters it reads.
-}
type alias Part =
    { code : String
    , holdsStream : Bool
    , reads : List Int
    }


{-| A process whose output the runtime keeps for a run over the same
tokens (rt.memoPipeline), in its parts, each made when it is first needed.
-}
kept : String -> List Part -> Written -> Written
kept name parts written =
    let
        cell =
            "M" ++ String.fromInt (List.length written.memos)

        definition =
            String.join "\n"
                (("R[" ++ quote name ++ "] = (P = []) => rt.memoPipeline(" ++ cell ++ ", P, [")
                    :: List.map (\made -> "    () => " ++ made.code ++ ",") parts
                    ++ [ "  ], " ++ list bool (List.map .holdsStream parts) ++ ", " ++ list (list String.fromInt) (List.map .reads parts) ++ ");" ]
                )
    in
    { written
        | memos = written.memos ++ [ "const " ++ cell ++ " = rt.memo(); // " ++ name ]
        , definitions = written.definitions ++ [ definition ]
    }


{-| A fused pipeline all of which WebAssembly takes: one module, which
reads what all its runs read.
-}
oneWasmModule : Fused -> Written -> Result String Written
oneWasmModule fused written =
    case Ir.inputWidthOf fused of
        Nothing ->
            Err ("'" ++ fused.name ++ "': cannot tell its input width")

        Just width ->
            let
                ( code, after ) =
                    wasmPart fused.runs width fused.paramWidth written

                reads =
                    Set.toList (Set.fromList (List.concatMap Ir.paramReads fused.runs))
            in
            Ok (kept fused.name [ { code = code, holdsStream = False, reads = reads } ] after)


{-| One run of a fused pipeline as a part of it: a stage the runtime
supplies, or kernels, in WebAssembly if that was asked for and can be.
-}
part : Options -> Int -> Run -> Written -> ( Part, Written )
part options paramWidth r written =
    let
        made code =
            { code = code, holdsStream = holdsStream r, reads = Ir.paramReads r }
    in
    case r of
        Whole stage ->
            ( made (wholeStream options stage), written )

        Kernels stages ->
            if options.wasm && Wasm.inWasm r then
                wasmPart [ r ] (inputWidth stages) paramWidth written
                    |> Tuple.mapFirst made

            else
                ( made (run options stages), written )


{-| A run after which the stream is whole again: where a later run over the
same tokens can start from.
-}
holdsStream : Run -> Bool
holdsStream r =
    case r of
        Whole (SortBy _) ->
            True

        Whole (GroupBy _ _) ->
            True

        Whole Reverse ->
            True

        _ ->
            False


{-| Runs as a WebAssembly module: what makes an instance of it here, and
its bytes among the modules.
-}
wasmPart : List Run -> Int -> Int -> Written -> ( String, Written )
wasmPart runs width paramWidth written =
    let
        made =
            Wasm.compilePipeline runs width paramWidth

        name =
            "W" ++ String.fromInt (List.length written.wasmModules)

        layout =
            E.encode 0
                (E.object
                    [ ( "outBase", E.int made.layout.outBase )
                    , ( "outWidth", E.int made.layout.outWidth )
                    , ( "inBase", E.int made.layout.inBase )
                    , ( "inWidth", E.int made.layout.inWidth )
                    , ( "inTokens", E.int made.layout.inTokens )
                    ]
                )

        bytes =
            String.join "," (List.map String.fromInt made.bytes)

        wasmModule =
            "const " ++ name ++ " = rt.wasmModule([" ++ bytes ++ "]); // " ++ String.join " → " (List.map runName runs)
    in
    ( "rt.wasmPipeline(" ++ name ++ ", " ++ layout ++ ", P)"
    , { written | wasmModules = written.wasmModules ++ [ wasmModule ] }
    )


runName : Run -> String
runName r =
    case r of
        Kernels stages ->
            String.join " → " (List.map .name stages)

        Whole stage ->
            case stage of
                SortBy _ ->
                    "sortBy"

                Identity ->
                    "identity"

                Reverse ->
                    "reverse"

                DupCat _ _ ->
                    "dupCat"

                DupZip _ _ ->
                    "dupZip"

                GroupBy _ _ ->
                    "groupBy"

                ReduceBy _ _ _ ->
                    "reduceBy"

                Named name _ ->
                    name



-- PIPELINES: stages the runtime joins up


pipeline : Options -> List Stage -> String
pipeline options stages =
    "rt.pipeline([" ++ String.join ", " (List.map (pipelineStage options) stages) ++ "])"


pipelineStage : Options -> Stage -> String
pipelineStage options stage =
    case stage of
        Named name args ->
            "R[" ++ quote name ++ "]([" ++ String.join ", " (List.map (expression options ownSlots) (List.concat args)) ++ "])"

        _ ->
            wholeStream options stage


{-| A stage that needs the whole stream: the runtime supplies each.
-}
wholeStream : Options -> Stage -> String
wholeStream options stage =
    let
        indexes keys =
            "[" ++ String.join ", " (List.map String.fromInt keys) ++ "]"
    in
    case stage of
        SortBy keys ->
            "rt.sortBy(" ++ indexes keys ++ ")"

        Identity ->
            "rt.identity()"

        Reverse ->
            "rt.reverse()"

        DupCat a b ->
            "rt.dupCat(" ++ pipeline options a ++ ", " ++ pipeline options b ++ ")"

        DupZip a b ->
            "rt.dupZip(" ++ pipeline options a ++ ", " ++ pipeline options b ++ ")"

        GroupBy keys _ ->
            "rt.groupBy(" ++ indexes keys ++ ")"

        ReduceBy _ keys fields ->
            let
                field ( index, op ) =
                    "{ index: " ++ String.fromInt index ++ ", fn: (" ++ local "#ra" ++ ", " ++ local "#rb" ++ ") => " ++ expression options ownSlots op ++ " }"
            in
            "rt.reduceBy(" ++ indexes keys ++ ", [" ++ String.join ", " (List.map field fields) ++ "])"

        Named name _ ->
            "R[" ++ quote name ++ "]()"



-- RUNS: kernels handing tokens straight to one another


run : Options -> List FusedStage -> String
run options stages =
    let
        last =
            List.length stages - 1

        written =
            List.indexedMap (\number stage -> runStage options (inRun options { number = number, isLast = number == last } stage)) stages
    in
    lines
        (List.concat
            [ [ "(() => { // run: " ++ String.join " → " (List.map .name stages)
              , "  let EMIT = (t) => {};"
              ]
            , List.concatMap .lines written
            , [ "  return {"
              , "    push(t) { st0(" ++ numbered (inputWidth stages) (\i -> "t[" ++ i ++ "]") ++ "); },"
              , "    end() { " ++ String.join " " (List.concatMap .atEnd written) ++ " },"
              , "    setEmit(e) { EMIT = e; },"
              , "  };"
              , "})()"
              ]
            ]
        )


{-| How wide the tokens a run takes are: its first kernel says.
-}
inputWidth : List FusedStage -> Int
inputWidth stages =
    Maybe.withDefault 0 (Maybe.map (\first -> first.kernel.inputWidth) (List.head stages))


{-| A stage of a run, with what writing it needs worked out once: its
number as its names carry it (`S0`, `st0`, `q0`), how its body loops, its
token as its function takes it, and its slots. A stage that feeds reads its
token from locals it can overwrite; one that does not, from its arguments.
-}
type alias RunStage =
    { kernel : Kernel
    , number : String
    , looping : Looping
    , hasPrologue : Bool
    , hasFlush : Bool
    , arguments : String -- a0, a1, …
    , tokenLocals : List String -- ij_0, ij_1, …
    , slots : Slots
    }


inRun : Options -> { number : Int, isLast : Bool } -> FusedStage -> RunStage
inRun options position stage =
    let
        looping =
            loopingOf stage.kernel
    in
    { kernel = stage.kernel
    , number = String.fromInt position.number
    , looping = looping
    , hasPrologue = not (List.isEmpty stage.kernel.prologue)
    , hasFlush = not (List.isEmpty stage.kernel.flush)
    , arguments = numbered stage.kernel.inputWidth (\i -> "a" ++ i)
    , tokenLocals = List.map (tokenLocal position.number) (List.range 0 (stage.kernel.inputWidth - 1))
    , slots = stageSlots options position looping stage
    }


{-| A prologue that feeds needs the list of tokens waiting, whatever the
body does.
-}
loopingOf : Kernel -> Looping
loopingOf kernel =
    if Tail.looping kernel.prologue /= Straight then
        Worklist

    else
        Tail.looping kernel.body


tokenLocal : Int -> Int -> String
tokenLocal stageNumber index =
    "i" ++ String.fromInt stageNumber ++ "_" ++ String.fromInt index


{-| The stage, and what the run's `end()` must do for it, in order: the
prologue if no token came, what is still waiting, the flush.
-}
runStage : Options -> RunStage -> { lines : List String, atEnd : List String }
runStage options stage =
    { lines = List.concat [ state options stage, prologue options stage, body options stage, flush options stage ]
    , atEnd =
        List.concat
            [ prologueCall stage
            , when (stage.looping == Worklist) [ "run" ++ stage.number ++ "();" ]
            , when stage.hasFlush [ "fl" ++ stage.number ++ "();" ]
            ]
    }


{-| A stage's state, as it starts:

    const S0 = new Float64Array(2);
    S0[0] = P[1];
    S0[1] = 0;

-}
state : Options -> RunStage -> List String
state options stage =
    ("  const S" ++ stage.number ++ " = new Float64Array(" ++ String.fromInt (List.length stage.kernel.stateInit) ++ ");")
        :: List.indexedMap (\i e -> "  " ++ stage.slots.state i ++ " = " ++ expression options stage.slots e ++ ";") stage.kernel.stateInit


{-| A stage's prologue, if it has one. It runs once: before the first
token, or at the end if none came.

    let seeded0 = false;
    function sd0() {
      if (seeded0) return;
      seeded0 = true;
      …the prologue
    }

-}
prologue : Options -> RunStage -> List String
prologue options stage =
    when stage.hasPrologue
        [ "  let seeded" ++ stage.number ++ " = false;"
        , "  function sd" ++ stage.number ++ "() {"
        , "    if (seeded" ++ stage.number ++ ") return;"
        , "    seeded" ++ stage.number ++ " = true;"
        , statements options stage.slots "    " stage.kernel.prologue
        , "  }"
        ]


prologueCall : RunStage -> List String
prologueCall stage =
    when stage.hasPrologue [ "sd" ++ stage.number ++ "();" ]


{-| A stage's flush, if it has one:

    function fl0() {
      …the flush
    }

-}
flush : Options -> RunStage -> List String
flush options stage =
    when stage.hasFlush
        [ "  function fl" ++ stage.number ++ "() {"
        , statements options stage.slots "    " stage.kernel.flush
        , "  }"
        ]


{-| A stage's function for a token, `stj(a0, …)`, as its body loops
(Umgeni.Pass.Tail says what the ways are).
-}
body : Options -> RunStage -> List String
body options stage =
    case stage.looping of
        Straight ->
            straight options stage

        Loop ->
            loop options stage

        Worklist ->
            worklist options stage


{-| A body that never feeds reads the token from its arguments. (In this
and the two after it, `sd1();` is there only if the stage has a prologue.)

    function st1(a0, a1, a2) {
      sd1();
      …the body
    }

-}
straight : Options -> RunStage -> List String
straight options stage =
    List.concat
        [ [ "  function st" ++ stage.number ++ "(" ++ stage.arguments ++ ") {" ]
        , List.map (\call -> "    " ++ call) (prologueCall stage)
        , [ statements options stage.slots "    " stage.kernel.body
          , "  }"
          ]
        ]


{-| A body whose every feed is a tail feed. The token goes into the
locals; a tail feed writes the next token over them and goes round, and
without one the body is done.

    function st0(a0, a1) {
      sd0();
      let i0_0 = a0, i0_1 = a1;
      for (;;) {
        …the body
        return;
      }
    }

-}
loop : Options -> RunStage -> List String
loop options stage =
    List.concat
        [ [ "  function st" ++ stage.number ++ "(" ++ stage.arguments ++ ") {" ]
        , List.map (\call -> "    " ++ call) (prologueCall stage)
        , [ "    " ++ declared (List.indexedMap (\i name -> name ++ " = a" ++ String.fromInt i) stage.tokenLocals)
          , "    for (;;) {"
          , statements options stage.slots "      " stage.kernel.body
          , "      return;"
          , "    }"
          , "  }"
          ]
        ]


{-| A body with a feed that something follows. The token goes onto the
list `q0`; `run0` takes each off into the locals and runs the body, which
may put more on, until none is left.

    const q0 = [];
    function run0() {
      if (q0.length === 0) return;
      let i0_0, i0_1;
      let T0 = q0.pop(); i0_0 = T0[0]; i0_1 = T0[1];
      for (;;) {
        …the body
        if (q0.length === 0) return;
        T0 = q0.pop(); i0_0 = T0[0]; i0_1 = T0[1];
      }
    }
    function st0(a0, a1) { sd0(); q0.push([a0, a1]); run0(); }

-}
worklist : Options -> RunStage -> List String
worklist options stage =
    let
        number =
            stage.number

        pop =
            ("T" ++ number ++ " = q" ++ number ++ ".pop(); ")
                ++ String.join " " (List.indexedMap (\i name -> name ++ " = T" ++ number ++ "[" ++ String.fromInt i ++ "];") stage.tokenLocals)

        pushAndRun =
            prologueCall stage ++ [ "q" ++ number ++ ".push([" ++ stage.arguments ++ "]);", "run" ++ number ++ "();" ]
    in
    [ "  const q" ++ number ++ " = [];"
    , "  function run" ++ number ++ "() {"
    , "    if (q" ++ number ++ ".length === 0) return;"
    , "    " ++ declared stage.tokenLocals
    , "    let " ++ pop
    , "    for (;;) {"
    , statements options stage.slots "      " stage.kernel.body
    , "      if (q" ++ number ++ ".length === 0) return;"
    , "      " ++ pop
    , "    }"
    , "  }"
    , "  function st" ++ number ++ "(" ++ stage.arguments ++ ") { " ++ String.join " " pushAndRun ++ " }"
    ]


{-| Locals declared in one `let`; nothing, if there are none (a token of no
numbers).
-}
declared : List String -> String
declared names =
    if List.isEmpty names then
        ""

    else
        "let " ++ String.join ", " names ++ ";"



-- STATEMENTS AND EXPRESSIONS


{-| Slots as an expression over a process's own parameters spells them:
`P`, as it was called with them. Such an expression (a stage's argument, a
reduction's operator) reads no state and no token and has no `>>` or `<<`,
so only `param` and `local` are ever asked for; the rest are here to make
up the record.
-}
ownSlots : Slots
ownSlots =
    { param = \i -> "P[" ++ String.fromInt i ++ "]"
    , state = \i -> "S[" ++ String.fromInt i ++ "]"
    , input = \i -> "IN[" ++ String.fromInt i ++ "]"
    , local = local
    , emit = \indent values -> indent ++ "emit([" ++ String.join ", " values ++ "]);"
    , feed = \indent values -> indent ++ "feed([" ++ String.join ", " values ++ "]);"
    , tailFeed = \indent values -> indent ++ "feed([" ++ String.join ", " values ++ "]);"
    }


{-| A stage of a run. Its parameters are what the pipeline gave it, as
expressions over the pipeline's own; `>>` calls the next stage, or `EMIT`
from the last; and `<<` puts a token on the list.
-}
stageSlots : Options -> { number : Int, isLast : Bool } -> Looping -> FusedStage -> Slots
stageSlots options position looping stage =
    let
        number =
            String.fromInt position.number

        given =
            List.map (expression options ownSlots) (List.concat stage.args)

        input =
            if looping == Straight then
                \i -> "a" ++ String.fromInt i

            else
                tokenLocal position.number

        next values =
            if position.isLast then
                "EMIT([" ++ String.join ", " values ++ "]);"

            else
                "st" ++ String.fromInt (position.number + 1) ++ "(" ++ String.join ", " values ++ ");"
    in
    { param = \i -> Maybe.withDefault "undefined" (List.head (List.drop i given))
    , state = \i -> "S" ++ number ++ "[" ++ String.fromInt i ++ "]"
    , input = input
    , local = local
    , emit = \indent values -> indent ++ next values
    , feed = \indent values -> indent ++ "q" ++ number ++ ".push([" ++ String.join ", " values ++ "]);"
    , tailFeed = \indent values -> indent ++ goRound input values
    }


{-| A tail feed. The next token is worked out whole, since its values read
this one's; then it is put in this one's locals, and the body goes round.

    { const n0 = (i0_0 + 1); const n1 = i0_1; i0_0 = n0; i0_1 = n1; continue; }

-}
goRound : (Int -> String) -> List String -> String
goRound tokenLocalOf values =
    "{ "
        ++ String.join " " (List.indexedMap (\i value -> "const n" ++ String.fromInt i ++ " = " ++ value ++ ";") values)
        ++ " "
        ++ String.join " " (List.indexedMap (\i _ -> tokenLocalOf i ++ " = n" ++ String.fromInt i ++ ";") values)
        ++ " continue; }"


statements : Options -> Slots -> String -> List Stmt -> String
statements options slots =
    Statements.statements
        { dialect = dialect options slots
        , slots = slots
        , bind = \name -> "let " ++ local name
        , before = operationsCounted options
        }


{-| With operations counted, a statement that does any adds them to `OPS`
before it does them.
-}
operationsCounted : Options -> Stmt -> List String
operationsCounted options st =
    let
        operations =
            List.sum (List.map Ir.opCount (Ir.stmtExprs st))
    in
    when (options.countOps && operations > 0) [ "OPS += " ++ String.fromInt operations ++ ";" ]


expression : Options -> Slots -> ScalarExpr -> String
expression options slots =
    CLike.expression (dialect options slots)


{-| JavaScript's spellings.
-}
dialect : Options -> Slots -> Dialect
dialect options slots =
    { number =
        \v ->
            if v < 0 then
                "(" ++ String.fromFloat v ++ ")"

            else
                String.fromFloat v
    , leaf = Statements.leaf slots
    , ofBool = \c -> "(" ++ c ++ " ? 1 : 0)"
    , truthy = \x -> "(" ++ x ++ " !== 0)"
    , select = \c a b -> "(" ++ c ++ " ? " ++ a ++ " : " ++ b ++ ")"
    , function = \f -> "Math." ++ f
    , eq = "==="
    , ne = "!=="
    , boolCond = options.boolCond
    }


{-| A local as JavaScript spells it.
-}
local : String -> String
local name =
    "_" ++ CLike.sanitize name



-- WHAT A HOST READS


signatures : Module -> E.Value
signatures library =
    E.object
        (List.map
            (\signature -> ( signature.name, E.list (\param -> E.object [ ( "name", E.string param.name ), ( "width", E.int param.width ) ]) signature.params ))
            library.signatures
        )


types : Module -> E.Value
types library =
    E.object
        (List.map
            (\layout ->
                ( layout.name
                , E.object
                    [ ( "width", E.int layout.width )
                    , ( "fields", E.object (List.map (\field -> ( field.path, E.object [ ( "at", E.int field.at ), ( "width", E.int field.width ) ] )) layout.fields) )
                    ]
                )
            )
            library.types
        )



-- HELPERS


{-| So many of something, each by its number, with commas between.
-}
numbered : Int -> (String -> String) -> String
numbered count each =
    String.join ", " (List.map (\i -> each (String.fromInt i)) (List.range 0 (count - 1)))


quote : String -> String
quote name =
    E.encode 0 (E.string name)


list : (a -> String) -> List a -> String
list each items =
    "[" ++ String.join "," (List.map each items) ++ "]"


bool : Bool -> String
bool b =
    if b then
        "true"

    else
        "false"

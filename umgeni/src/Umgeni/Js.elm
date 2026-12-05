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
import Umgeni.ByKey as ByKey exposing (ByKey, Taken(..))
import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.CLike.Statements as Statements exposing (Slots)
import Umgeni.Ir as Ir exposing (Fused, FusedStage, Kernel, Module, Process(..), Run(..), ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Ir.Wire as Wire
import Umgeni.Lists as Lists exposing (Position, lines, mapThrough, when)
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Results as Results
import Umgeni.Wasm as Wasm


type alias Options =
    { wasm : Bool -- WebAssembly where it can be, JavaScript for the rest
    , boolCond : Bool -- a condition as `a < b`, not by way of 1 and 0
    , countOps : Bool -- count the IR operations done as the code runs
    }


generate : Options -> Module -> Result String String
generate options library =
    Results.fold (define options) nothingWritten library.processes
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
            , List.map hostProcess library.host
            , written.wasmModules
            , written.memos
            , when options.countOps [ "let OPS = 0;" ]
            , written.definitions
            , [ "rt.nameParams(R, " ++ E.encode 0 (Wire.signatures library) ++ ");"
              , "rt.describeTypes(R, " ++ E.encode 0 (Wire.types library) ++ ");"
              ]
            , when options.countOps [ "rt.describeOps(R, () => OPS);" ]
            , [ "return R;"
              , "}"
              ]
            ]
        )


{-| A place for a process the host supplies, which it fills before any
process that names it is made.
-}
hostProcess : { host | name : String } -> String
hostProcess { name } =
    "R[" ++ quote name ++ "] = rt.hostProcess(R, " ++ quote name ++ ");"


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
            Ok (kept kernel.name [ kernelAlone options kernel ] written)

        PipelineProcess { name, stages } ->
            let
                definition =
                    "R[" ++ quote name ++ "] = (P = []) => " ++ pipeline options stages ++ ";"
            in
            Ok { written | definitions = written.definitions ++ [ definition ] }

        FusedProcess fused ->
            if options.wasm && wholeInWasm fused then
                oneWasmModule fused written

            else
                let
                    ( parts, after ) =
                        mapThrough (part options fused.paramWidth) (ByKey.taken fused.runs) written
                in
                Ok (kept fused.name parts after)


{-| A kernel by itself is a run of one, its arguments its own parameters.
-}
kernelAlone : Options -> Kernel -> Part
kernelAlone options kernel =
    let
        params =
            List.range 0 (kernel.paramWidth - 1)

        alone =
            { name = kernel.name, kernel = kernel, args = [ List.map Param params ] }
    in
    { code = runOfKernels options [ alone ], holdsStream = False, reads = params }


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

        holdStream =
            list bool (List.map .holdsStream parts)

        read =
            list (list String.fromInt) (List.map .reads parts)

        definition =
            String.join "\n"
                (("R[" ++ quote name ++ "] = (P = []) => rt.memoPipeline(" ++ cell ++ ", P, [")
                    :: List.map (\made -> "    () => " ++ made.code ++ ",") parts
                    ++ [ "  ], " ++ holdStream ++ ", " ++ read ++ ");" ]
                )
    in
    { written
        | memos = written.memos ++ [ "const " ++ cell ++ " = rt.memo(); // " ++ name ]
        , definitions = written.definitions ++ [ definition ]
    }


{-| Whether a fused pipeline can be one WebAssembly module: each of its
runs can be, and so can the tokens it is given. A pipeline with no kernel
in it, only sorts and the like, does not say how wide its tokens are, and
stays in JavaScript.
-}
wholeInWasm : Fused -> Bool
wholeInWasm fused =
    List.all Wasm.inWasm fused.runs
        && Maybe.withDefault False (Maybe.map Wasm.crosses (Ir.inputWidthOf fused))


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


{-| One part of a fused pipeline: a stage the runtime supplies; kernels,
in WebAssembly if that was asked for and can be; or a stretch that works
key by key, which holds the stream as the sort in it would have.
-}
part : Options -> Int -> Taken -> Written -> ( Part, Written )
part options paramWidth taken written =
    case taken of
        Keyed stretch ->
            let
                reads =
                    Ir.paramReads (Kernels stretch.stages) ++ Ir.paramReads (Whole (ReduceBy stretch.width [] stretch.fields))
            in
            ( { code = byKey options stretch, holdsStream = True, reads = Set.toList (Set.fromList reads) }, written )

        AsItIs run ->
            let
                made code =
                    { code = code, holdsStream = holdsStream run, reads = Ir.paramReads run }
            in
            case run of
                Whole stage ->
                    ( made (wholeStream options stage), written )

                Kernels stages ->
                    if options.wasm && Wasm.inWasm run then
                        wasmPart [ run ] (inputWidth stages) paramWidth written
                            |> Tuple.mapFirst made

                    else
                        ( made (runOfKernels options stages), written )


{-| A run after which the stream is whole again: where a later run over the
same tokens can start from.
-}
holdsStream : Run -> Bool
holdsStream run =
    case run of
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
runName run =
    case run of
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
            "R[" ++ quote name ++ "]([" ++ String.join ", " (List.map (overParams options) (List.concat args)) ++ "])"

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
            "rt.reduceBy(" ++ indexes keys ++ ", [" ++ String.join ", " (List.map (reducedField options) fields) ++ "])"

        Named name _ ->
            "R[" ++ quote name ++ "]()"


{-| A field a ReduceBy reduces, with its operator as a function of what
there is so far and the newcomer.
-}
reducedField : Options -> ( Int, ScalarExpr ) -> String
reducedField options ( index, operator ) =
    ("{ index: " ++ String.fromInt index)
        ++ (", fn: (" ++ local "#ra" ++ ", " ++ local "#rb" ++ ") => " ++ overParams options operator ++ " }")



-- RUNS: kernels handing tokens straight to one another


runOfKernels : Options -> List FusedStage -> String
runOfKernels options stages =
    let
        written =
            Lists.mapWithPosition (\position stage -> writtenStage options (stageAt options position stage)) stages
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


stageAt : Options -> Position -> FusedStage -> RunStage
stageAt options position stage =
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
writtenStage : Options -> RunStage -> { lines : List String, atEnd : List String }
writtenStage options stage =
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
    let
        starts i initial =
            "  " ++ stage.slots.state i ++ " = " ++ expression options stage.slots initial ++ ";"
    in
    ("  const S" ++ stage.number ++ " = new Float64Array(" ++ String.fromInt (List.length stage.kernel.stateInit) ++ ");")
        :: List.indexedMap starts stage.kernel.stateInit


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

        fromToken i name =
            name ++ " = T" ++ number ++ "[" ++ String.fromInt i ++ "];"

        pop =
            ("T" ++ number ++ " = q" ++ number ++ ".pop(); ")
                ++ String.join " " (List.indexedMap fromToken stage.tokenLocals)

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



-- BY KEY: kernels and a reduction, each key's state and sums in its own place


{-| A stretch that works key by key (Umgeni.ByKey), with no sort. This,

    Showing : Pixel >> Pixel
        ∀ (x, y, C) with T = ×[ 1 - C.a ] by (@y, @x)
            >> (x, y, C × T)

    … → GroupBy stable (@y, @x) → Showing → ReduceBy (@y, @x; C ⊕ +)

becomes one stage. The runtime (`rt.byKey`) gives every key a cell as its
first token comes, and hands each token over with its cell. What a kernel
keeps is a table with a row for each cell, and so is what the reduction has
so far (`KEPT`, and `SEEN` for whether a cell has had a token). The tables
start with no room, and the runtime asks for more as the cells mount up
(`grow`). The kernels are written as in a run, each calling the next, and
the last calls the reduction:

    () => rt.byKey([1, 0], () => { // by key: Showing, then ReduceBy
      let CELL = 0;
      let S0 = new Float64Array(0);
      function st0(a0, a1, a2, a3, a4, a5) {
        …the body, its running product at S0[CELL]
        st1(a0, a1, (a2 * _T), …);
      }
      let KEPT = new Float64Array(0);
      let SEEN = new Uint8Array(0);
      function st1(a0, a1, a2, a3, a4, a5) {
        const at = 6 * CELL;
        if (SEEN[CELL] === 0) { SEEN[CELL] = 1; KEPT[at] = a0; … return; }
        { const __ra = KEPT[at + 2], __rb = a2; KEPT[at + 2] = (__ra + __rb); }
        …
      }
      return {
        grow(cells) { S0 = rt.grown(S0, cells, 1, 1); KEPT = rt.grown(KEPT, cells, 6, 0); SEEN = rt.grown(SEEN, cells, 1, 0); },
        take(t, cell) { CELL = cell; st0(t[0], …); },
        give(cell, emit) { if (SEEN[cell] !== 0) { const at = 6 * cell; emit([KEPT[at], …]); } },
      };
    }),

-}
byKey : Options -> ByKey -> String
byKey options stretch =
    let
        reduction =
            String.fromInt (List.length stretch.stages)

        firstWidth =
            if List.isEmpty stretch.stages then
                stretch.width

            else
                inputWidth stretch.stages

        called =
            String.join ", then " (List.map .name stretch.stages ++ [ "ReduceBy" ])

        stages =
            List.indexedMap (stageByKey options) stretch.stages

        grown table width fill =
            table ++ " = rt.grown(" ++ table ++ ", cells, " ++ width ++ ", " ++ fill ++ ");"

        tablesGrown =
            List.concatMap .grown stages
                ++ [ grown "KEPT" (String.fromInt stretch.width) "0", grown "SEEN" "1" "0" ]
    in
    lines
        (List.concat
            [ [ "rt.byKey([" ++ String.join ", " (List.map String.fromInt stretch.keys) ++ "], () => { // by key: " ++ called
              , "  let CELL = 0;"
              ]
            , List.concatMap .lines stages
            , reductionByKey options reduction stretch
            , [ "  return {"
              , "    grow(cells) { " ++ String.join " " tablesGrown ++ " },"
              , "    take(t, cell) { CELL = cell; st0(" ++ numbered firstWidth (\i -> "t[" ++ i ++ "]") ++ "); },"
              , "    give(cell, emit) { if (SEEN[cell] !== 0) { const at = " ++ String.fromInt stretch.width ++ " * cell; emit([" ++ numbered stretch.width soFar ++ "]); } },"
              , "  };"
              , "})"
              ]
            ]
        )


{-| A number of what the reduction has so far for a cell, `at` being where
the cell's row starts.
-}
soFar : String -> String
soFar i =
    if i == "0" then
        "KEPT[at]"

    else
        "KEPT[at + " ++ i ++ "]"


{-| A kernel of a stretch by key: a stage of a run, never the last (after
the kernels comes the reduction). If it keeps a running sum by the key,
that is one number for each cell, in the table `Sj`, and a new cell's is
the sum's identity: `grown` is how the table is given more room.

sugar.mooi wrote the sum as state: the sum, the last token's key field by
field, and whether a token has come, which it asks about before it trusts
the sum. In a cell the answers are known: the key is the token's own, and
a token has come or the sum is still its identity. So those are locals
here that say so, and only the sum is kept.

    let S0 = new Float64Array(0);
    function st0(a0, a1, a2, a3, a4, a5) {
      let K0_1 = a1, K0_2 = a0, K0_3 = 1;
      …the body, its sum at S0[CELL]
    }

-}
stageByKey : Options -> Int -> FusedStage -> { lines : List String, grown : List String }
stageByKey options number stage =
    let
        inARun =
            stageAt options { number = number, isLast = False } stage

        slots =
            inARun.slots

        keys =
            case stage.kernel.access of
                Just (Ir.Scan scan) ->
                    scan.keys

                _ ->
                    []

        table =
            "S" ++ inARun.number

        known i =
            "K" ++ inARun.number ++ "_" ++ String.fromInt i

        inCell i =
            if i == 0 then
                table ++ "[CELL]"

            else
                known i

        byCell =
            { slots | state = inCell }

        keeps =
            not (List.isEmpty stage.kernel.stateInit)

        identity =
            Maybe.withDefault "0" (Maybe.map (expression options byCell) (List.head stage.kernel.stateInit))

        knownInACell =
            List.indexedMap (\i key -> known (i + 1) ++ " = " ++ slots.input key) keys
                ++ [ known (List.length keys + 1) ++ " = 1" ]
    in
    { lines =
        List.concat
            [ when keeps [ "  let " ++ table ++ " = new Float64Array(0);" ]
            , [ "  function st" ++ inARun.number ++ "(" ++ inARun.arguments ++ ") {" ]
            , when keeps [ "    " ++ declared knownInACell ]
            , [ statements options byCell "    " stage.kernel.body
              , "  }"
              ]
            ]
    , grown = when keeps [ table ++ " = rt.grown(" ++ table ++ ", cells, 1, " ++ identity ++ ");" ]
    }


{-| The reduction of a stretch by key, as the function after the last
kernel's. The first token of a key is kept whole, and each one after it is
combined into what is kept, field by field as the `ReduceBy` says, the
operator an expression over what there is so far and the newcomer.
-}
reductionByKey : Options -> String -> ByKey -> List String
reductionByKey options number stretch =
    let
        width =
            String.fromInt stretch.width

        combined ( index, operator ) =
            ("    { const " ++ local "#ra" ++ " = " ++ soFar (String.fromInt index) ++ ", " ++ local "#rb" ++ " = a" ++ String.fromInt index ++ "; ")
                ++ (soFar (String.fromInt index) ++ " = " ++ overParams options operator ++ "; }")
    in
    List.concat
        [ [ "  let KEPT = new Float64Array(0);"
          , "  let SEEN = new Uint8Array(0);"
          , "  function st" ++ number ++ "(" ++ numbered stretch.width (\i -> "a" ++ i) ++ ") {"
          , "    const at = " ++ width ++ " * CELL;"
          , "    if (SEEN[CELL] === 0) {"
          , "      SEEN[CELL] = 1;"
          , "      " ++ String.join " " (List.map (\i -> soFar (String.fromInt i) ++ " = a" ++ String.fromInt i ++ ";") (List.range 0 (stretch.width - 1)))
          , "      return;"
          , "    }"
          ]
        , List.map combined stretch.fields
        , [ "  }" ]
        ]



-- STATEMENTS AND EXPRESSIONS


{-| An expression over a process's own parameters: `P`, as it was called
with them. A stage's argument and a reduction's operator are such; they
are worked out where there is no kernel, so no state and no token.
-}
overParams : Options -> ScalarExpr -> String
overParams options =
    let
        param i =
            "P[" ++ String.fromInt i ++ "]"
    in
    CLike.expression (dialect options (Statements.leafOverParams { param = param, local = local }))


{-| A stage of a run. Its parameters are what the pipeline gave it, as
expressions over the pipeline's own; `>>` calls the next stage, or `EMIT`
from the last; and `<<` puts a token on the list.
-}
stageSlots : Options -> Position -> Looping -> FusedStage -> Slots
stageSlots options position looping stage =
    let
        number =
            String.fromInt position.number

        given =
            List.map (overParams options) (List.concat stage.args)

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


statements : Options -> Slots -> String -> List Statement -> String
statements options slots =
    Statements.statements
        { dialect = dialect options (Statements.leaf slots)
        , slots = slots
        , bind = \name -> "let " ++ local name
        , before = operationsCounted options
        }


{-| With operations counted, a statement that does any adds them to `OPS`
before it does them.
-}
operationsCounted : Options -> Statement -> List String
operationsCounted options statement =
    let
        operations =
            List.sum (List.map Ir.opCount (Ir.statementExprs statement))
    in
    when (options.countOps && operations > 0) [ "OPS += " ++ String.fromInt operations ++ ";" ]


expression : Options -> Slots -> ScalarExpr -> String
expression options slots =
    CLike.expression (dialect options (Statements.leaf slots))


{-| JavaScript's spellings, around how a slot or a local is spelled.
-}
dialect : Options -> (ScalarExpr -> String) -> Dialect
dialect options leaf =
    { number =
        \value ->
            if value < 0 then
                "(" ++ String.fromFloat value ++ ")"

            else
                String.fromFloat value
    , leaf = leaf
    , ofBool = \truth -> "(" ++ truth ++ " ? 1 : 0)"
    , truthy = \value -> "(" ++ value ++ " !== 0)"
    , select = \condition then_ else_ -> "(" ++ condition ++ " ? " ++ then_ ++ " : " ++ else_ ++ ")"
    , function = \name -> "Math." ++ name
    , eq = "==="
    , ne = "!=="
    , boolCond = options.boolCond
    }


{-| A local as JavaScript spells it.
-}
local : String -> String
local name =
    "_" ++ CLike.sanitize name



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
bool value =
    if value then
        "true"

    else
        "false"

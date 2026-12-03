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
import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.Ir as Ir exposing (Fused, FusedStage, Kernel, Module, Process(..), Run(..), ScalarExpr(..), Stage(..), Stmt(..))
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Wasm as Wasm


type alias Options =
    { wasm : Bool -- WebAssembly where it can be, JavaScript for the rest
    , boolCond : Bool -- a condition as `a < b`, not by way of 1 and 0
    , countOps : Bool -- count the IR operations done as the code runs
    }


generate : Options -> Module -> Result String String
generate o m =
    List.foldl (\p so -> Result.andThen (define o p) so) (Ok { wasmModules = [], memos = [], definitions = [] }) m.processes
        |> Result.map
            (\written ->
                String.join "\n"
                    (List.concat
                        [ [ "(rt) => {"
                          , "const R = Object.create(null);"
                          ]

                        -- a place for each process the host supplies
                        , List.map (\h -> "R[" ++ quote h.name ++ "] = rt.hostProcess(R, " ++ quote h.name ++ ");") m.host
                        , written.wasmModules
                        , written.memos
                        , when o.countOps [ "let OPS = 0;" ]
                        , written.definitions

                        -- what lets a host pass parameters by name, and read tokens by field
                        , [ "rt.nameParams(R, " ++ E.encode 0 (signatures m) ++ ");"
                          , "rt.describeTypes(R, " ++ E.encode 0 (types m) ++ ");"
                          ]
                        , when o.countOps [ "rt.describeOps(R, () => OPS);" ]
                        , [ "return R;"
                          , "}"
                          ]
                        ]
                    )
            )


{-| What has been written so far: the WebAssembly modules, the places
where output is kept between runs, and the processes' definitions.
-}
type alias Written =
    { wasmModules : List String
    , memos : List String
    , definitions : List String
    }


define : Options -> Process -> Written -> Result String Written
define o process written =
    case process of
        KernelProcess k ->
            -- a kernel by itself is a run of one, its arguments its own parameters
            let
                slots =
                    List.range 0 (k.paramWidth - 1)
            in
            Ok (kept k.name [ run o [ { name = k.name, kernel = k, args = [ List.map Param slots ] } ] ] [ False ] [ slots ] written)

        PipelineProcess p ->
            Ok { written | definitions = written.definitions ++ [ "R[" ++ quote p.name ++ "] = (P = []) => " ++ pipeline o p.stages ++ ";" ] }

        FusedProcess f ->
            fused o f written


{-| A process whose output the runtime keeps for a run over the same
tokens (rt.memoPipeline): its parts, each made when it is first needed;
which of them hold a whole stream; and the parameters each reads.
-}
kept : String -> List String -> List Bool -> List (List Int) -> Written -> Written
kept name parts barrier reads written =
    let
        cell =
            "M" ++ String.fromInt (List.length written.memos)

        definition =
            String.join "\n"
                (("R[" ++ quote name ++ "] = (P = []) => rt.memoPipeline(" ++ cell ++ ", P, [")
                    :: List.map (\part -> "    () => " ++ part ++ ",") parts
                    ++ [ "  ], " ++ list bool barrier ++ ", " ++ list (list String.fromInt) reads ++ ");" ]
                )
    in
    { written
        | memos = written.memos ++ [ "const " ++ cell ++ " = rt.memo(); // " ++ name ]
        , definitions = written.definitions ++ [ definition ]
    }


fused : Options -> Fused -> Written -> Result String Written
fused o f written =
    if o.wasm && List.all Wasm.inWasm f.runs then
        -- the whole pipeline is one module, which reads what all its runs read
        case Ir.inputWidthOf f of
            Nothing ->
                Err ("'" ++ f.name ++ "': cannot tell its input width")

            Just width ->
                let
                    ( part, after ) =
                        wasmPart f.runs width f.paramWidth written
                in
                Ok (kept f.name [ part ] [ False ] [ List.sort (unique (List.concatMap Ir.paramReads f.runs)) ] after)

    else
        let
            ( parts, after ) =
                List.foldl
                    (\r ( done, w ) ->
                        case r of
                            Whole stage ->
                                ( done ++ [ wholeStream o stage ], w )

                            Kernels stages ->
                                if o.wasm && Wasm.inWasm r then
                                    wasmPart [ r ] (Maybe.withDefault 0 (Maybe.map (\st -> st.kernel.inputWidth) (List.head stages))) f.paramWidth w
                                        |> Tuple.mapFirst (\part -> done ++ [ part ])

                                else
                                    ( done ++ [ run o stages ], w )
                    )
                    ( [], written )
                    f.runs
        in
        Ok (kept f.name parts (List.map holdsStream f.runs) (List.map Ir.paramReads f.runs) after)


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


{-| Runs as a WebAssembly module: its bytes among the modules, and what
makes an instance of it here.
-}
wasmPart : List Run -> Int -> Int -> Written -> ( String, Written )
wasmPart runs inputWidth paramWidth written =
    let
        made =
            Wasm.compilePipeline runs inputWidth paramWidth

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
    in
    ( "rt.wasmPipeline(" ++ name ++ ", " ++ layout ++ ", P)"
    , { written
        | wasmModules =
            written.wasmModules
                ++ [ "const " ++ name ++ " = rt.wasmModule([" ++ String.join "," (List.map String.fromInt made.bytes) ++ "]); // " ++ String.join " → " (List.map runName runs) ]
      }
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
pipeline o stages =
    let
        stage s =
            case s of
                Named name args ->
                    "R[" ++ quote name ++ "]([" ++ String.join ", " (List.map (expression o ownSlots) (List.concat args)) ++ "])"

                _ ->
                    wholeStream o s
    in
    "rt.pipeline([" ++ String.join ", " (List.map stage stages) ++ "])"


{-| A stage that needs the whole stream: the runtime supplies each.
-}
wholeStream : Options -> Stage -> String
wholeStream o stage =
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
            "rt.dupCat(" ++ pipeline o a ++ ", " ++ pipeline o b ++ ")"

        DupZip a b ->
            "rt.dupZip(" ++ pipeline o a ++ ", " ++ pipeline o b ++ ")"

        GroupBy keys _ ->
            "rt.groupBy(" ++ indexes keys ++ ")"

        ReduceBy _ keys fields ->
            let
                field ( index, op ) =
                    "{ index: " ++ String.fromInt index ++ ", fn: (" ++ local "#ra" ++ ", " ++ local "#rb" ++ ") => " ++ expression o ownSlots op ++ " }"
            in
            "rt.reduceBy(" ++ indexes keys ++ ", [" ++ String.join ", " (List.map field fields) ++ "])"

        Named name _ ->
            "R[" ++ quote name ++ "]()"



-- RUNS: kernels handing tokens straight to one another


run : Options -> List FusedStage -> String
run o stages =
    let
        last =
            List.length stages - 1

        made =
            List.indexedMap (\j st -> runStage o j (j < last) st) stages

        firstWidth =
            Maybe.withDefault 0 (Maybe.map (\st -> st.kernel.inputWidth) (List.head stages))
    in
    lines
        (List.concat
            [ [ "(() => { // run: " ++ String.join " → " (List.map .name stages)
              , "  let EMIT = (t) => {};"
              ]
            , List.concatMap .lines made
            , [ "  return {"
              , "    push(t) { st0(" ++ numbered firstWidth (\i -> "t[" ++ i ++ "]") ++ "); },"
              , "    end() { " ++ String.join " " (List.concatMap .atEnd made) ++ " },"
              , "    setEmit(e) { EMIT = e; },"
              , "  };"
              , "})()"
              ]
            ]
        )


{-| Stage j of a run: its state `Sj`, its prologue `sdj` if it has one, its
body `stj(a0, …)` and its flush `flj`; and what the run's `end()` must do
for it, in order: the prologue if no token came, what is still waiting,
the flush.
-}
runStage : Options -> Int -> Bool -> FusedStage -> { lines : List String, atEnd : List String }
runStage o j hasNext st =
    let
        k =
            st.kernel

        n =
            String.fromInt j

        shape =
            loopingOf k

        -- a stage that feeds reads its token from locals it can overwrite; one that does not, from its arguments
        inputs =
            List.map (\i -> "i" ++ n ++ "_" ++ String.fromInt i) (List.range 0 (k.inputWidth - 1))

        env =
            stageSlots o st j hasNext (shape /= Straight)

        seeded =
            not (List.isEmpty k.prologue)

        flushes =
            not (List.isEmpty k.flush)
    in
    { lines =
        List.concat
            [ [ "  const S" ++ n ++ " = new Float64Array(" ++ String.fromInt (List.length k.stateInit) ++ ");" ]
            , List.indexedMap (\i e -> "  S" ++ n ++ "[" ++ String.fromInt i ++ "] = " ++ expression o env e ++ ";") k.stateInit
            , when seeded
                [ "  let seeded" ++ n ++ " = false;"
                , "  function sd" ++ n ++ "() {"
                , "    if (seeded" ++ n ++ ") return;"
                , "    seeded" ++ n ++ " = true;"
                , statements o env "    " k.prologue
                , "  }"
                ]
            , body o env n shape seeded inputs k
            , when flushes
                [ "  function fl" ++ n ++ "() {"
                , statements o env "    " k.flush
                , "  }"
                ]
            ]
    , atEnd =
        List.concat
            [ when seeded [ "sd" ++ n ++ "();" ]
            , when (shape == Worklist) [ "run" ++ n ++ "();" ]
            , when flushes [ "fl" ++ n ++ "();" ]
            ]
    }


{-| A prologue that feeds needs the list of tokens waiting, whatever the
body does.
-}
loopingOf : Kernel -> Looping
loopingOf k =
    if Tail.looping k.prologue /= Straight then
        Worklist

    else
        Tail.looping k.body


{-| The body as `stj(a0, …)`, in the stage's shape.
-}
body : Options -> Slots -> String -> Looping -> Bool -> List String -> Kernel -> List String
body o env n shape seeded inputs k =
    let
        params =
            numbered k.inputWidth (\i -> "a" ++ i)

        seed =
            when seeded [ "    sd" ++ n ++ "();" ]

        -- the locals a feeding stage reads its token from, declared (nothing, if a token is no numbers)
        declare initial =
            if List.isEmpty inputs then
                ""

            else
                "let " ++ String.join ", " (List.indexedMap initial inputs) ++ ";"

        pop =
            "T" ++ n ++ " = q" ++ n ++ ".pop(); " ++ String.join " " (List.indexedMap (\i name -> name ++ " = T" ++ n ++ "[" ++ String.fromInt i ++ "];") inputs)
    in
    case shape of
        Straight ->
            List.concat
                [ [ "  function st" ++ n ++ "(" ++ params ++ ") {" ]
                , seed
                , [ statements o env "    " k.body
                  , "  }"
                  ]
                ]

        Loop ->
            -- the token into the locals, then the body: round again on a tail feed, and otherwise done
            List.concat
                [ [ "  function st" ++ n ++ "(" ++ params ++ ") {" ]
                , seed
                , [ "    " ++ declare (\i name -> name ++ " = a" ++ String.fromInt i)
                  , "    for (;;) {"
                  , statements o env "      " k.body
                  , "      return;"
                  , "    }"
                  , "  }"
                  ]
                ]

        Worklist ->
            -- the token onto the list; runj takes each off into the locals and runs the body until none is left
            [ "  const q" ++ n ++ " = [];"
            , "  function run" ++ n ++ "() {"
            , "    if (q" ++ n ++ ".length === 0) return;"
            , "    " ++ declare (\_ name -> name)
            , "    let " ++ pop
            , "    for (;;) {"
            , statements o env "      " k.body
            , "      if (q" ++ n ++ ".length === 0) return;"
            , "      " ++ pop
            , "    }"
            , "  }"
            , "  function st"
                ++ n
                ++ "("
                ++ params
                ++ ") { "
                ++ (if seeded then
                        "sd" ++ n ++ "(); "

                    else
                        ""
                   )
                ++ "q"
                ++ n
                ++ ".push(["
                ++ params
                ++ "]); run"
                ++ n
                ++ "(); }"
            ]



-- STATEMENTS AND EXPRESSIONS


{-| How a kernel's slots are spelled where it stands, and what its `>>` and
`<<` come to.
-}
type alias Slots =
    { param : Int -> String
    , state : Int -> String
    , input : Int -> String
    , emit : List String -> String
    , feed : List String -> String
    , tailFeed : List String -> String
    }


{-| Slots as an expression over a process's own parameters spells them:
`P`, as it was called with them. Such an expression (a stage's argument, a
reduction's operator) reads no state and no token and has no `>>` or `<<`,
so only `param` is ever asked for; the rest are here to make up the record.
-}
ownSlots : Slots
ownSlots =
    { param = \i -> "P[" ++ String.fromInt i ++ "]"
    , state = \i -> "S[" ++ String.fromInt i ++ "]"
    , input = \i -> "IN[" ++ String.fromInt i ++ "]"
    , emit = \values -> "emit([" ++ String.join ", " values ++ "]);"
    , feed = \values -> "feed([" ++ String.join ", " values ++ "]);"
    , tailFeed = \values -> "feed([" ++ String.join ", " values ++ "]);"
    }


{-| Stage j of a run. Its parameters are what the pipeline gave it, as
expressions over the pipeline's own; `>>` calls the next stage, or `EMIT`
from the last; `<<` puts a token on the list; and a tail feed sets the
token's locals (the new values first, since they read the old) and goes
round.
-}
stageSlots : Options -> FusedStage -> Int -> Bool -> Bool -> Slots
stageSlots o st j hasNext feeds =
    let
        n =
            String.fromInt j

        args =
            List.map (expression o ownSlots) (List.concat st.args)

        input i =
            if feeds then
                "i" ++ n ++ "_" ++ String.fromInt i

            else
                "a" ++ String.fromInt i
    in
    { param = \i -> Maybe.withDefault "undefined" (List.head (List.drop i args))
    , state = \i -> "S" ++ n ++ "[" ++ String.fromInt i ++ "]"
    , input = input
    , emit =
        \values ->
            if hasNext then
                "st" ++ String.fromInt (j + 1) ++ "(" ++ String.join ", " values ++ ");"

            else
                "EMIT([" ++ String.join ", " values ++ "]);"
    , feed = \values -> "q" ++ n ++ ".push([" ++ String.join ", " values ++ "]);"
    , tailFeed =
        \values ->
            "{ "
                ++ String.join " " (List.indexedMap (\i v -> "const n" ++ String.fromInt i ++ " = " ++ v ++ ";") values)
                ++ " "
                ++ String.join " " (List.indexedMap (\i _ -> input i ++ " = n" ++ String.fromInt i ++ ";") values)
                ++ " continue; }"
    }


statements : Options -> Slots -> String -> List Stmt -> String
statements o env indent stmts =
    let
        counted st =
            let
                ops =
                    List.sum (List.map Ir.opCount (Ir.stmtExprs st))
            in
            when (o.countOps && ops > 0) [ indent ++ "OPS += " ++ String.fromInt ops ++ ";" ]

        values =
            List.map (expression o env)

        one st =
            case st of
                Let name e ->
                    [ indent ++ "let " ++ local name ++ " = " ++ expression o env e ++ ";" ]

                Assign name e ->
                    [ indent ++ local name ++ " = " ++ expression o env e ++ ";" ]

                SetState index e ->
                    [ indent ++ env.state index ++ " = " ++ expression o env e ++ ";" ]

                Emit vs ->
                    [ indent ++ env.emit (values vs) ]

                Feed vs ->
                    [ indent ++ env.feed (values vs) ]

                TailFeed vs ->
                    [ indent ++ env.tailFeed (values vs) ]

                If cond then_ else_ ->
                    List.concat
                        [ [ indent ++ "if (" ++ CLike.condition (dialect o env) cond ++ ") {"
                          , statements o env (indent ++ "  ") then_
                          ]
                        , when (not (List.isEmpty else_))
                            [ indent ++ "} else {"
                            , statements o env (indent ++ "  ") else_
                            ]
                        , [ indent ++ "}" ]
                        ]

                Forward _ ->
                    []
    in
    lines (List.concatMap (\st -> counted st ++ one st) stmts)


expression : Options -> Slots -> ScalarExpr -> String
expression o env =
    CLike.expression (dialect o env)


{-| JavaScript's spellings.
-}
dialect : Options -> Slots -> Dialect
dialect o env =
    { number =
        \v ->
            if v < 0 then
                "(" ++ String.fromFloat v ++ ")"

            else
                String.fromFloat v
    , leaf =
        \e ->
            case e of
                Param i ->
                    env.param i

                State i ->
                    env.state i

                Input i ->
                    env.input i

                Local name ->
                    local name

                _ ->
                    ""
    , ofBool = \c -> "(" ++ c ++ " ? 1 : 0)"
    , truthy = \x -> "(" ++ x ++ " !== 0)"
    , select = \c a b -> "(" ++ c ++ " ? " ++ a ++ " : " ++ b ++ ")"
    , function = \f -> "Math." ++ f
    , eq = "==="
    , ne = "!=="
    , boolCond = o.boolCond
    }


{-| A local as JavaScript spells it.
-}
local : String -> String
local name =
    "_" ++ CLike.sanitize name



-- WHAT A HOST READS


signatures : Module -> E.Value
signatures m =
    E.object
        (List.map
            (\signature -> ( signature.name, E.list (\param -> E.object [ ( "name", E.string param.name ), ( "width", E.int param.width ) ]) signature.params ))
            m.signatures
        )


types : Module -> E.Value
types m =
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
            m.types
        )



-- HELPERS


{-| Lines joined, with nothing for a line that is empty.
-}
lines : List String -> String
lines all =
    String.join "\n" (List.filter (\line -> line /= "") all)


when : Bool -> List a -> List a
when condition items =
    if condition then
        items

    else
        []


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


unique : List comparable -> List comparable
unique items =
    List.foldl
        (\item seen ->
            if List.member item seen then
                seen

            else
                seen ++ [ item ]
        )
        []
        items

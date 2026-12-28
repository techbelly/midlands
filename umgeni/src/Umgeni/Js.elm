module Umgeni.Js exposing (Options, generate)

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
    { wasm : Bool
    , boolCond : Bool
    , countOps : Bool
    }


generate : Options -> Module -> Result String String
generate options library =
    Results.fold (define options) nothingWritten library.processes
        |> Result.map (wholeLibrary options library)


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


hostProcess : { host | name : String } -> String
hostProcess { name } =
    "R[" ++ quote name ++ "] = rt.hostProcess(R, " ++ quote name ++ ");"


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


kernelAlone : Options -> Kernel -> Part
kernelAlone options kernel =
    let
        params =
            List.range 0 (kernel.paramWidth - 1)

        alone =
            { name = kernel.name, kernel = kernel, args = [ List.map Param params ] }
    in
    { code = runOfKernels options [ alone ], holdsStream = False, reads = params }


type alias Part =
    { code : String
    , holdsStream : Bool
    , reads : List Int
    }


{-| A process whose output the runtime keeps for a run over the same tokens, defined in its parts.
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


wholeInWasm : Fused -> Bool
wholeInWasm fused =
    List.all Wasm.inWasm fused.runs
        && Maybe.withDefault False (Maybe.map Wasm.crosses (Ir.inputWidthOf fused))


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


{-| A run after which the stream is whole again: where a later run over the same tokens can start.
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


{-| Runs as a WebAssembly module: what makes an instance of it, and its bytes among the modules.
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


reducedField : Options -> ( Int, ScalarExpr ) -> String
reducedField options ( index, operator ) =
    ("{ index: " ++ String.fromInt index)
        ++ (", fn: (" ++ local "#ra" ++ ", " ++ local "#rb" ++ ") => " ++ overParams options operator ++ " }")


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


inputWidth : List FusedStage -> Int
inputWidth stages =
    Maybe.withDefault 0 (Maybe.map (\first -> first.kernel.inputWidth) (List.head stages))


type alias RunStage =
    { kernel : Kernel
    , number : String
    , looping : Looping
    , hasPrologue : Bool
    , hasFlush : Bool
    , arguments : String
    , tokenLocals : List String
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


loopingOf : Kernel -> Looping
loopingOf kernel =
    if Tail.looping kernel.prologue /= Straight then
        Worklist

    else
        Tail.looping kernel.body


tokenLocal : Int -> Int -> String
tokenLocal stageNumber index =
    "i" ++ String.fromInt stageNumber ++ "_" ++ String.fromInt index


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


state : Options -> RunStage -> List String
state options stage =
    let
        starts i initial =
            "  " ++ stage.slots.state i ++ " = " ++ expression options stage.slots initial ++ ";"
    in
    ("  const S" ++ stage.number ++ " = new Float64Array(" ++ String.fromInt (List.length stage.kernel.stateInit) ++ ");")
        :: List.indexedMap starts stage.kernel.stateInit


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


flush : Options -> RunStage -> List String
flush options stage =
    when stage.hasFlush
        [ "  function fl" ++ stage.number ++ "() {"
        , statements options stage.slots "    " stage.kernel.flush
        , "  }"
        ]


body : Options -> RunStage -> List String
body options stage =
    case stage.looping of
        Straight ->
            straight options stage

        Loop ->
            loop options stage

        Worklist ->
            worklist options stage


straight : Options -> RunStage -> List String
straight options stage =
    List.concat
        [ [ "  function st" ++ stage.number ++ "(" ++ stage.arguments ++ ") {" ]
        , List.map (\call -> "    " ++ call) (prologueCall stage)
        , [ statements options stage.slots "    " stage.kernel.body
          , "  }"
          ]
        ]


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


{-| Locals declared in one `let`; nothing, if there are none.
-}
declared : List String -> String
declared names =
    if List.isEmpty names then
        ""

    else
        "let " ++ String.join ", " names ++ ";"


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


{-| A number of what the reduction has so far for a cell, `at` being where the cell's row starts.
-}
soFar : String -> String
soFar i =
    if i == "0" then
        "KEPT[at]"

    else
        "KEPT[at + " ++ i ++ "]"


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


{-| An expression over a process's own parameters, `P`: it has no state and no token to read.
-}
overParams : Options -> ScalarExpr -> String
overParams options =
    let
        param i =
            "P[" ++ String.fromInt i ++ "]"
    in
    CLike.expression (dialect options (Statements.leafOverParams { param = param, local = local }))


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


{-| A tail feed: the next token worked out whole and put in this one's locals, then `continue`.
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


{-| With operations counted, the line that adds a statement's to `OPS` before it does them.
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


local : String -> String
local name =
    "_" ++ CLike.sanitize name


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

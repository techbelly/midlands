module Umgeni.Gpu.Lower exposing (Options, Over(..), Pass, Plan, defaultStackCap, lower)

import Set
import Umgeni.Gpu.Sink exposing (Access(..), Binding, Role(..), Sink)
import Umgeni.Gpu.Stage as Stage exposing (Stages)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (Fused, FusedStage, Module, Process(..), Run(..), ScalarExpr, Stage(..))
import Umgeni.Lists exposing (lines, when)


{-| `extent` is how many values each GroupBy key has, major first; `stackCap` how many tokens may wait.
-}
type alias Options =
    { extent : List Int
    , sink : Sink
    , stackCap : Int
    }


defaultStackCap : Int
defaultStackCap =
    128


type alias Plan =
    { name : String
    , passes : List Pass
    , inputWidth : Int
    , paramWidth : Int
    , extent : List Int
    , cells : Int
    , grids : List String
    , metaBytes : Int
    , workgroupSize : Int
    }


type alias Pass =
    { name : String
    , wgsl : String
    , bindings : List Binding
    , over : Over
    }


{-| How many threads a pass wants: one for each token, or one for each segment of the grid.
-}
type Over
    = Tokens
    | Segments


{-| The plan for the pipeline of that name in a compiled library, or why there is none.
-}
lower : Options -> Module -> String -> Result String Plan
lower options library name =
    case List.filter (\process -> Ir.processName process == name) library.processes of
        (FusedProcess fused) :: _ ->
            lowerFused options fused

        _ ->
            Err ("'" ++ name ++ "' is not a fused pipeline")


lowerFused : Options -> Fused -> Result String Plan
lowerFused options fused =
    let
        keys =
            List.length options.extent
    in
    if keys < 1 || keys > 2 then
        refuse fused.name ("grids have one or two keys, given " ++ String.fromInt keys ++ " extents")

    else
        case Ir.inputWidthOf fused of
            Nothing ->
                refuse fused.name "cannot tell its input width"

            Just inputWidth ->
                walk options fused fused.runs (atTheStart inputWidth)
                    |> Result.andThen (close options fused options.sink)
                    |> Result.map (plan options fused inputWidth)


plan : Options -> Fused -> Int -> Walk -> Plan
plan options fused inputWidth walked =
    { name = fused.name
    , passes = walked.passes
    , inputWidth = inputWidth
    , paramWidth = fused.paramWidth
    , extent = options.extent
    , cells = List.product options.extent
    , grids = walked.grids
    , metaBytes = metaBytes
    , workgroupSize = Wgsl.workgroupSize
    }


refuse : String -> String -> Result String a
refuse pipeline why =
    Err ("'" ++ pipeline ++ "': " ++ why)


type alias Walk =
    { passes : List Pass
    , grids : List String
    , grid : Maybe Grid
    , width : Int
    , kernels : List FusedStage
    }


atTheStart : Int -> Walk
atTheStart inputWidth =
    { passes = [], grids = [], grid = Nothing, width = inputWidth, kernels = [] }


walk : Options -> Fused -> List Run -> Walk -> Result String Walk
walk options fused runs soFar =
    let
        inOrder written =
            refuse fused.name (written ++ " needs the whole stream in order, which has no parallel lowering")
    in
    case runs of
        [] ->
            Ok soFar

        (Kernels stages) :: rest ->
            walk options fused rest { soFar | kernels = soFar.kernels ++ stages }

        (Whole Identity) :: rest ->
            walk options fused rest soFar

        (Whole (GroupBy keys stable)) :: (Whole (ReduceBy width reducedBy fields)) :: rest ->
            let
                grouping =
                    { keys = keys, stable = stable, width = width, reducedBy = reducedBy, fields = fields }
            in
            group options fused grouping soFar
                |> Result.andThen (walk options fused rest)

        (Whole (GroupBy _ _)) :: _ ->
            refuse fused.name "GroupBy without a ReduceBy after it needs a sort, which has no parallel lowering"

        (Whole (ReduceBy _ _ _)) :: _ ->
            refuse fused.name "ReduceBy without a GroupBy before it"

        (Whole (SortBy _)) :: _ ->
            inOrder "SortBy"

        (Whole Reverse) :: _ ->
            inOrder "Reverse"

        (Whole (DupCat _ _)) :: _ ->
            inOrder "DupCat"

        (Whole (DupZip _ _)) :: _ ->
            inOrder "DupZip"

        (Whole (Named name _)) :: _ ->
            refuse fused.name ("'" ++ name ++ "' was not fused into the pipeline")


group : Options -> Fused -> Grouping -> Walk -> Result String Walk
group options fused grouping soFar =
    let
        standingAs grid closed =
            { closed | grids = closed.grids ++ List.map .buffer grid.fields, grid = Just grid, width = grid.width }
    in
    gridOf fused.name options.extent (List.length soFar.grids) grouping
        |> Result.andThen (\grid -> Result.map (standingAs grid) (close options fused (gridSink grid) soFar))


{-| The walk with the kernels met so far made a pass, whose last `>>` goes to `sink`.
-}
close : Options -> Fused -> Sink -> Walk -> Result String Walk
close options fused sink soFar =
    let
        settings =
            { pipeline = fused.name, cap = options.stackCap, sink = sink }

        threads =
            case soFar.grid of
                Just grid ->
                    overSegments grid

                Nothing ->
                    overTokens soFar.width

        widthAfter =
            List.head (List.reverse soFar.kernels)
                |> Maybe.map (\last -> last.kernel.outputWidth)
                |> Maybe.withDefault soFar.width
    in
    pass settings fused.paramWidth soFar.kernels threads
        |> Result.map (\one -> { soFar | passes = soFar.passes ++ [ one ], width = widthAfter, kernels = [] })


type alias Grouping =
    { keys : List Int
    , stable : Bool
    , width : Int
    , reducedBy : List Int
    , fields : List ( Int, ScalarExpr )
    }


{-| What `GroupBy → ReduceBy` leaves: a buffer for each reduced field, a cell in it for each key tuple.
-}
type alias Grid =
    { keys : List Int
    , fields : List { slot : Int, buffer : String }
    , width : Int
    }


{-| The grid a `GroupBy → ReduceBy` makes, or why it makes none; its buffers are numbered from `first`.
-}
gridOf : String -> List Int -> Int -> Grouping -> Result String Grid
gridOf pipeline extent first { keys, stable, width, reducedBy, fields } =
    let
        adds ( _, operator ) =
            case operator of
                Ir.Bin "add" _ _ ->
                    True

                _ ->
                    False

        slots =
            Set.fromList (keys ++ List.map Tuple.first fields)

        buffered i ( slot, _ ) =
            { slot = slot, buffer = "G" ++ String.fromInt (first + i) }
    in
    if reducedBy /= keys then
        refuse pipeline "ReduceBy reduces by other keys than the GroupBy before it groups by"

    else if stable then
        refuse pipeline "GroupBy stable cannot lower to atomic grids (order would matter)"

    else if List.length keys /= List.length extent then
        refuse pipeline
            (("GroupBy has " ++ String.fromInt (List.length keys) ++ " keys, ")
                ++ ("but the host gave " ++ String.fromInt (List.length extent) ++ " extents")
            )

    else if not (List.all adds fields) then
        refuse pipeline "ReduceBy combines a field with an operator that has no atomic (only '+' so far)"

    else if Set.size slots /= width then
        refuse pipeline "a grid holds keys and reduced fields only; the token has other fields too"

    else
        Ok
            { keys = keys
            , width = width
            , fields = List.indexedMap buffered fields
            }


fixedScale : String
fixedScale =
    "65536.0"


gridSink : Grid -> Sink
gridSink grid =
    { bindings = List.map (\field -> Binding field.buffer ForGrid ReadWrite "array<atomic<i32>>") grid.fields
    , emit = addIntoGrid grid
    }


addIntoGrid : Grid -> String -> List String -> String
addIntoGrid grid indent values =
    let
        key i =
            Wgsl.nth values (Maybe.withDefault -1 (List.head (List.drop i grid.keys)))

        minorKey =
            if List.length grid.keys == 2 then
                "  let k1 = i32(floor(" ++ key 1 ++ "));"

            else
                "  let k1 = 0;"

        added field =
            "    atomicAdd(&" ++ field.buffer ++ "[gi], i32(round(" ++ Wgsl.nth values field.slot ++ " * " ++ fixedScale ++ ")));"
    in
    String.join "\n"
        (List.map (\line -> indent ++ line)
            (List.concat
                [ [ "{"
                  , "  let k0 = i32(floor(" ++ key 0 ++ "));"
                  , minorKey
                  , "  if (k0 >= i32(META.segBase) && k0 < i32(META.segEnd) && k1 >= 0 && k1 < i32(META.minor)) {"
                  , "    let gi = u32(k0) * META.minor + u32(k1);"
                  ]
                , List.map added grid.fields
                , [ "  }"
                  , "}"
                  ]
                ]
            )
        )


type alias Threads =
    { over : Over
    , how : String
    , width : Int
    , majorKey : Maybe Int
    , uploaded : List Binding
    , grids : List Binding
    , claim : List String
    , run : List String
    }


overTokens : Int -> Threads
overTokens width =
    let
        slot number =
            "INBUF[i * " ++ String.fromInt width ++ "u + " ++ String.fromInt number ++ "u]"
    in
    { over = Tokens
    , how = "one thread per token"
    , width = width
    , majorKey = Nothing
    , uploaded = [ Binding "INBUF" ForInput Read "array<f32>" ]
    , grids = []
    , claim =
        [ "  let i = gid.x;"
        , "  if (i >= META.n) { return; }"
        ]
    , run = [ "  st0(" ++ slotsOf width slot ++ ");" ]
    }


overSegments : Grid -> Threads
overSegments grid =
    let
        majorKey =
            List.head grid.keys

        slot number =
            case List.filter (\field -> field.slot == number) grid.fields of
                field :: _ ->
                    "f32(" ++ field.buffer ++ "[gi]) / " ++ fixedScale

                [] ->
                    if majorKey == Just number then
                        "f32(seg) + 0.5"

                    else
                        "f32(m) + 0.5"
    in
    { over = Segments
    , how = "one thread per segment of the grid"
    , width = grid.width
    , majorKey = majorKey
    , uploaded = []
    , grids = List.map (\field -> Binding field.buffer ForGrid Read "array<i32>") grid.fields
    , claim =
        [ "  let seg = gid.x + META.segBase;"
        , "  if (seg >= META.segEnd) { return; }"
        ]
    , run =
        [ "  for (var m = META.minBase; m < META.minEnd; m += 1u) {"
        , "    let gi = seg * META.minor + m;"
        , "    st0(" ++ slotsOf grid.width slot ++ ");"
        , "  }"
        ]
    }


pass : Stage.Settings -> Int -> List FusedStage -> Threads -> Result String Pass
pass settings paramWidth kernels threads =
    let
        name =
            if List.isEmpty kernels then
                "(→)"

            else
                String.join " → " (List.map .name kernels)

        bindings stages =
            List.concat
                [ [ meta ]
                , threads.uploaded
                , when (paramWidth > 0) [ Binding "P" ForParams Read "array<f32>" ]
                , threads.grids
                , when stages.overflows [ Binding "OVERFLOW" ForOverflow ReadWrite "atomic<u32>" ]
                , settings.sink.bindings
                ]

        title =
            name ++ ", " ++ threads.how ++ " (generated from Nile IR)"

        main stages =
            List.concat [ threads.claim, stages.atStart, threads.run, stages.atEnd ]

        written stages =
            { name = name
            , over = threads.over
            , bindings = bindings stages
            , wgsl = shader title (bindings stages) stages (main stages)
            }
    in
    Result.map written (Stage.stages settings threads.width threads.majorKey kernels)


shader : String -> List Binding -> Stages -> List String -> String
shader title bindings stages main =
    let
        declared i binding =
            "@group(0) @binding(" ++ String.fromInt i ++ ") var<" ++ storage binding.access ++ "> " ++ binding.name ++ " : " ++ binding.wgslType ++ ";"
    in
    lines
        (List.concat
            [ [ "// " ++ title
              , metaStruct
              ]
            , List.indexedMap declared bindings
            , stages.declarations
            , stages.functions
            , [ "@compute @workgroup_size(" ++ String.fromInt Wgsl.workgroupSize ++ ")"
              , "fn main(@builtin(global_invocation_id) gid : vec3<u32>) {"
              ]
            , main
            , [ "}" ]
            ]
        )
        ++ "\n"


storage : Access -> String
storage access =
    case access of
        Uniform ->
            "uniform"

        Read ->
            "storage, read"

        ReadWrite ->
            "storage, read_write"


metaStruct : String
metaStruct =
    "struct Meta { n : u32, major : u32, minor : u32, segBase : u32, segEnd : u32, minBase : u32, minEnd : u32, pad : u32 }"


metaBytes : Int
metaBytes =
    32


meta : Binding
meta =
    Binding "META" ForMeta Uniform "Meta"


{-| A token's slots, each spelled by its number, with commas between.
-}
slotsOf : Int -> (Int -> String) -> String
slotsOf width each =
    String.join ", " (List.map each (List.range 0 (width - 1)))

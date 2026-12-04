module Umgeni.Gpu.Lower exposing (Options, Over(..), Pass, Plan, defaultStackCap, lower)

{-| A fused pipeline for the GPU: a plan of compute passes, each a WGSL
shader with the buffers it wants.

This directory makes two things, and they are separate. A **plan** is a
whole pipeline as passes (this module, with Umgeni.Gpu.Stage for the
kernels of one pass and Umgeni.Gpu.Sink for where the last `>>` goes). A
**texture** is one process from a point to a colour, written as a WGSL
function for a fragment shader to call (Umgeni.Gpu.Texture). Both write
statements through Umgeni.Gpu.Wgsl, and Umgeni.Gpu.Wire is a plan as JSON.

The lowering walks the pipeline's runs once, knowing at each step how the
stream stands on the GPU. There are two ways it can stand:

  - as **tokens**: a buffer of n tokens, which is how the host uploads the
    input;
  - as a **grid**: a cell for each tuple of keys, each holding the sum of a
    field over the tokens that had those keys. That is what
    `GroupBy → ReduceBy` leaves.

Each run of kernels becomes one pass, and how the stream stands says how
the pass runs:

  - over tokens, a thread to each token. The thread runs the kernels on its
    token, each handing its output straight to the next;
  - over a grid, a thread to each value of the major key (a **segment**: a
    row of pixels, say). The thread walks the minor key in order, makes
    each cell a token again and runs the kernels on it, keeping state of
    its own; at the end of its segment the kernels' flushes run.

A pass ends where the stream is grouped, and its last kernel's `>>` adds
into the grid. The last pass's `>>` goes where the host says (a `Sink`).

So a rasterizer is two passes. A thread to each curve cuts it into edge
samples and adds each into its pixel's cell. Then a thread to each row
sums along the row and writes coverage.

What makes this sound is in the Nile, and a pipeline that does not say it
is refused, with a reason that names what is missing:

  - `GroupBy` must not be `stable`, and the `ReduceBy` after it must
    combine with `+`. Threads add into a cell in no order, and only an
    unordered sum does not mind;
  - a kernel may keep state only where it declares a scan or a window by
    the grid's major key, which is what says one segment does not need
    another (Umgeni.Gpu.Stage);
  - `SortBy`, `Reverse`, `DupCat` and `DupZip` need the whole stream in
    order, and are refused.

One thing is assumed and not checked. A cell's key is given back to the
kernels as its number and a half (`seg + 0.5`), so the keys must have been
pixel centres to begin with, as the rasterizers' are.

Sums are kept in fixed point, 16 bits past the point, because what the GPU
can add into from many threads at once is an integer.

-}

import Set
import Umgeni.Gpu.Sink exposing (Access(..), Binding, Role(..), Sink)
import Umgeni.Gpu.Stage as Stage exposing (Stages)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (Fused, FusedStage, Module, Process(..), Run(..), ScalarExpr, Stage(..))
import Umgeni.Lists exposing (lines, when)


type alias Options =
    { extent : List Int -- how many values each GroupBy key has, the major first: for a frame, its height and width
    , sink : Sink
    , stackCap : Int -- how many waiting tokens a thread's list holds
    }


{-| What a list holds if the host does not say. It bounds how many tokens
wait at once, not how much work is done: a kernel that cuts its token in
two and takes one half first leaves one waiting for each cut it is deep.
-}
defaultStackCap : Int
defaultStackCap =
    128


{-| What a host needs to run a pipeline: the passes in order, and the
sizes of the buffers they share.
-}
type alias Plan =
    { name : String
    , passes : List Pass
    , inputWidth : Int
    , paramWidth : Int
    , extent : List Int
    , cells : Int -- the grid's size: the extents multiplied
    , grids : List String -- the grid buffers by name, each `cells` 32-bit integers
    , metaBytes : Int -- the size of the META uniform
    , workgroupSize : Int -- threads to a group, as every shader declares
    }


type alias Pass =
    { name : String
    , wgsl : String
    , bindings : List Binding -- in binding order
    , over : Over
    }


{-| How many threads a pass wants: one for each token, or one for each
segment of the grid.
-}
type Over
    = Tokens
    | Segments


{-| The plan for the pipeline of that name in a compiled library, or why
there is none.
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


{-| Why a pipeline has no plan.
-}
refuse : String -> String -> Result String a
refuse pipeline why =
    Err ("'" ++ pipeline ++ "': " ++ why)



-- THE WALK


{-| Where the walk has got to: the passes made, how the stream stands (a
grid, or tokens so wide), and the kernels met since the last pass ended.
-}
type alias Walk =
    { passes : List Pass
    , grids : List String
    , grid : Maybe Grid
    , width : Int
    , kernels : List FusedStage
    }


{-| Before the first run: the host's tokens, so wide.
-}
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


{-| A `GroupBy → ReduceBy`: the pass before it ends in a grid, and the
stream stands as that grid from here.
-}
group : Options -> Fused -> Grouping -> Walk -> Result String Walk
group options fused grouping soFar =
    let
        standingAs grid closed =
            { closed | grids = closed.grids ++ List.map .buffer grid.fields, grid = Just grid, width = grid.width }
    in
    gridOf fused.name options.extent (List.length soFar.grids) grouping
        |> Result.andThen (\grid -> Result.map (standingAs grid) (close options fused (gridSink grid) soFar))


{-| The kernels met so far made a pass, whose last `>>` goes to `sink`. How
the stream stands says what its threads are for.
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



-- GRIDS


{-| A `GroupBy` and the `ReduceBy` after it, as the Nile has them.
-}
type alias Grouping =
    { keys : List Int -- what the GroupBy groups by
    , stable : Bool
    , width : Int -- the token's
    , reducedBy : List Int -- what the ReduceBy takes for one group
    , fields : List ( Int, ScalarExpr ) -- each slot the ReduceBy reduces, and the operator
    }


{-| What `GroupBy → ReduceBy` leaves: a buffer for each reduced field, a
cell in it for each tuple of keys.
-}
type alias Grid =
    { keys : List Int -- the token's key slots, the major first
    , fields : List { slot : Int, buffer : String } -- each reduced slot, and the buffer that holds its sums
    , width : Int -- the token's
    }


{-| The grid a `GroupBy → ReduceBy` makes, if the two say enough for one.
Its buffers are named G0, G1, … from `first`.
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
        -- a cell of the grid is a group only if both name the same keys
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


{-| What a cell's sum is multiplied by to be kept as an integer.
-}
fixedScale : String
fixedScale =
    "65536.0"


{-| The sink of a pass that ends in a grid: the token's keys say which
cell, and each reduced field is added into it. A token whose row is not in
the band being worked on, or whose column is not in the grid, is dropped.
-}
gridSink : Grid -> Sink
gridSink grid =
    { bindings = List.map (\field -> Binding field.buffer ForGrid ReadWrite "array<atomic<i32>>") grid.fields
    , emit = addIntoGrid grid
    }


{-| A token's reduced fields, each added into its cell:

    {
      let k0 = i32(floor(a1));
      let k1 = i32(floor(a0));
      if (k0 >= i32(META.segBase) && k0 < i32(META.segEnd) && k1 >= 0 && k1 < i32(META.minor)) {
        let gi = u32(k0) * META.minor + u32(k1);
        atomicAdd(&G0[gi], i32(round(a2 * 65536.0)));
      }
    }

-}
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



-- THE TWO KINDS OF PASS


{-| What a pass's threads are for, and so how each runs the kernels.
-}
type alias Threads =
    { over : Over
    , how : String -- in words, for the shader's first line
    , width : Int -- how wide the tokens the first kernel takes are
    , majorKey : Maybe Int -- the slot the grid's major key comes in by, where there is a grid
    , uploaded : List Binding -- the tokens the host uploaded, where the threads read them
    , grids : List Binding -- the grid's buffers, where the threads read those
    , claim : List String -- which token or segment is this thread's; if none, it has nothing to do
    , run : List String -- each of its tokens to the first kernel
    }


{-| A thread to each input token.
-}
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


{-| A thread to each value of the grid's major key, walking the minor key.
A cell becomes a token again: a reduced field is its sum, and a key is the
middle of its cell.
-}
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


{-| The kernels as a pass whose threads run so. Its bindings are in the
order a host fills them: META, the tokens uploaded, the parameters if the
pipeline has any, the grids read, the overflow word if a stage has a list,
and the sink's.

A thread claims what is its own, starts the stages, runs them on its
tokens and, where it has a segment that ends, flushes them.

-}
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


{-| A shader's text: its bindings declared in their order, the stages'
declarations and functions, and `main`, which every thread runs.
-}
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


{-| How a buffer is declared, by what the shader does with it.
-}
storage : Access -> String
storage access =
    case access of
        Uniform ->
            "uniform"

        Read ->
            "storage, read"

        ReadWrite ->
            "storage, read_write"



-- META: what every pass is told


{-| Every pass reads the same uniform: how many tokens there are, the
grid's extents, and the band of the grid to work on (segments segBase to
segEnd, minor keys minBase to minEnd), so that a host can keep a pass to a
path's bounding box. Eight 32-bit words, in this order.
-}
metaStruct : String
metaStruct =
    "struct Meta { n : u32, major : u32, minor : u32, segBase : u32, segEnd : u32, minBase : u32, minEnd : u32, pad : u32 }"


metaBytes : Int
metaBytes =
    32


meta : Binding
meta =
    Binding "META" ForMeta Uniform "Meta"



-- HELPERS


{-| A token's slots, each spelled by its number, with commas between.
-}
slotsOf : Int -> (Int -> String) -> String
slotsOf width each =
    String.join ", " (List.map each (List.range 0 (width - 1)))

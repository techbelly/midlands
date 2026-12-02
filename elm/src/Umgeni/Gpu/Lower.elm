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

import Umgeni.Gpu.Sink exposing (Access(..), Binding, Role(..), Sink)
import Umgeni.Gpu.Stage as Stage exposing (Stages)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (Fused, FusedStage, Module, Process(..), Run(..), ScalarExpr, Stage(..))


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
lower options m name =
    case List.filter (\p -> Ir.processName p == name) m.processes of
        (FusedProcess fused) :: _ ->
            lowerFused options fused

        _ ->
            Err ("'" ++ name ++ "' is not a fused pipeline")


lowerFused : Options -> Fused -> Result String Plan
lowerFused options fused =
    let
        refuse why =
            Err ("'" ++ fused.name ++ "': " ++ why)

        keys =
            List.length options.extent
    in
    if keys < 1 || keys > 2 then
        refuse ("grids have one or two keys, given " ++ String.fromInt keys ++ " extents")

    else
        case Ir.inputWidthOf fused of
            Nothing ->
                refuse "cannot tell its input width"

            Just inputWidth ->
                walk options fused fused.runs { passes = [], grids = [], grid = Nothing, width = inputWidth, kernels = [] }
                    |> Result.andThen (close options fused options.sink)
                    |> Result.map
                        (\done ->
                            { name = fused.name
                            , passes = done.passes
                            , inputWidth = inputWidth
                            , paramWidth = fused.paramWidth
                            , extent = options.extent
                            , cells = List.product options.extent
                            , grids = done.grids
                            , metaBytes = metaBytes
                            , workgroupSize = Wgsl.workgroupSize
                            }
                        )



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


walk : Options -> Fused -> List Run -> Walk -> Result String Walk
walk options fused runs so =
    let
        refuse why =
            Err ("'" ++ fused.name ++ "': " ++ why)

        inOrder written =
            refuse (written ++ " needs the whole stream in order, which has no parallel lowering")
    in
    case runs of
        [] ->
            Ok so

        (Kernels stages) :: rest ->
            walk options fused rest { so | kernels = so.kernels ++ stages }

        (Whole Identity) :: rest ->
            walk options fused rest so

        (Whole (GroupBy keys stable)) :: (Whole (ReduceBy width reducedBy fields)) :: rest ->
            -- the pass before ends in a grid, and the stream stands as that grid from here
            (if reducedBy /= keys then
                -- a cell of the grid is a group only if both name the same keys
                refuse "ReduceBy reduces by other keys than the GroupBy before it groups by"

             else
                gridOf fused.name options.extent (List.length so.grids) keys stable width fields
            )
                |> Result.andThen
                    (\grid ->
                        close options fused (gridSink grid) so
                            |> Result.map (\closed -> { closed | grids = closed.grids ++ List.map Tuple.second grid.fields, grid = Just grid, width = grid.width })
                    )
                |> Result.andThen (walk options fused rest)

        (Whole (GroupBy _ _)) :: _ ->
            refuse "GroupBy without a ReduceBy after it needs a sort, which has no parallel lowering"

        (Whole (ReduceBy _ _ _)) :: _ ->
            refuse "ReduceBy without a GroupBy before it"

        (Whole (SortBy _)) :: _ ->
            inOrder "SortBy"

        (Whole Reverse) :: _ ->
            inOrder "Reverse"

        (Whole (DupCat _ _)) :: _ ->
            inOrder "DupCat"

        (Whole (DupZip _ _)) :: _ ->
            inOrder "DupZip"

        (Whole (Named name _)) :: _ ->
            refuse ("'" ++ name ++ "' was not fused into the pipeline")


{-| The kernels met so far made a pass, whose last `>>` goes to `sink`.
-}
close : Options -> Fused -> Sink -> Walk -> Result String Walk
close options fused sink so =
    let
        settings =
            { pipeline = fused.name, cap = options.stackCap, sink = sink }

        made =
            case so.grid of
                Just grid ->
                    segmentsPass settings fused.paramWidth grid so.kernels

                Nothing ->
                    tokensPass settings fused.paramWidth so.width so.kernels

        widthAfter =
            List.head (List.reverse so.kernels)
                |> Maybe.map (\last -> last.kernel.outputWidth)
                |> Maybe.withDefault so.width
    in
    Result.map (\one -> { so | passes = so.passes ++ [ one ], width = widthAfter, kernels = [] }) made



-- GRIDS


{-| What `GroupBy → ReduceBy` leaves: a buffer for each reduced field, a
cell in it for each tuple of keys.
-}
type alias Grid =
    { keys : List Int -- the token's key slots, the major first
    , fields : List ( Int, String ) -- each reduced slot, and the buffer that holds its sums
    , width : Int -- the token's
    }


{-| The grid a `GroupBy → ReduceBy` makes, if the two say enough for one.
Its buffers are named G0, G1, … from `first`.
-}
gridOf : String -> List Int -> Int -> List Int -> Bool -> Int -> List ( Int, ScalarExpr ) -> Result String Grid
gridOf name extent first keys stable width fields =
    let
        refuse why =
            Err ("'" ++ name ++ "': " ++ why)

        adds ( _, op ) =
            case op of
                Ir.Bin "add" _ _ ->
                    True

                _ ->
                    False

        slots =
            unique (keys ++ List.map Tuple.first fields)
    in
    if stable then
        refuse "GroupBy stable cannot lower to atomic grids (order would matter)"

    else if List.length keys /= List.length extent then
        refuse ("GroupBy has " ++ String.fromInt (List.length keys) ++ " keys, but the host gave " ++ String.fromInt (List.length extent) ++ " extents")

    else if not (List.all adds fields) then
        refuse "ReduceBy combines a field with an operator that has no atomic (only '+' so far)"

    else if List.length slots /= width then
        refuse "a grid holds keys and reduced fields only; the token has other fields too"

    else
        Ok
            { keys = keys
            , width = width
            , fields = List.indexedMap (\i ( slot, _ ) -> ( slot, "G" ++ String.fromInt (first + i) )) fields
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
    { bindings = List.map (\( _, buffer ) -> Binding buffer ForGrid ReadWrite "array<atomic<i32>>") grid.fields
    , emit =
        \indent values ->
            let
                key i =
                    Wgsl.nth values (Maybe.withDefault -1 (List.head (List.drop i grid.keys)))
            in
            String.join "\n"
                (List.map (\line -> indent ++ line)
                    (List.concat
                        [ [ "{"
                          , "  let k0 = i32(floor(" ++ key 0 ++ "));"
                          , if List.length grid.keys == 2 then
                                "  let k1 = i32(floor(" ++ key 1 ++ "));"

                            else
                                "  let k1 = 0;"
                          , "  if (k0 >= i32(META.segBase) && k0 < i32(META.segEnd) && k1 >= 0 && k1 < i32(META.minor)) {"
                          , "    let gi = u32(k0) * META.minor + u32(k1);"
                          ]
                        , List.map (\( slot, buffer ) -> "    atomicAdd(&" ++ buffer ++ "[gi], i32(round(" ++ Wgsl.nth values slot ++ " * " ++ fixedScale ++ ")));") grid.fields
                        , [ "  }"
                          , "}"
                          ]
                        ]
                    )
                )
    }



-- THE TWO KINDS OF PASS


{-| A thread to each input token.
-}
tokensPass : Stage.Settings -> Int -> Int -> List FusedStage -> Result String Pass
tokensPass settings paramWidth width stages =
    Stage.stages settings width Nothing stages
        |> Result.map
            (\made ->
                pass Tokens
                    "one thread per token"
                    settings
                    paramWidth
                    stages
                    made
                    { input = [ Binding "INBUF" ForInput Read "array<f32>" ], grids = [] }
                    (List.concat
                        [ [ "  let i = gid.x;"
                          , "  if (i >= META.n) { return; }"
                          ]
                        , made.atStart
                        , [ "  st0(" ++ slotsOf width (\k -> "INBUF[i * " ++ String.fromInt width ++ "u + " ++ String.fromInt k ++ "u]") ++ ");" ]
                        ]
                    )
            )


{-| A thread to each value of the grid's major key, walking the minor key.
A cell becomes a token again: a reduced field is its sum, and a key is the
middle of its cell.
-}
segmentsPass : Stage.Settings -> Int -> Grid -> List FusedStage -> Result String Pass
segmentsPass settings paramWidth grid stages =
    let
        majorKey =
            List.head grid.keys

        slot i =
            case List.filter (\( reduced, _ ) -> reduced == i) grid.fields of
                ( _, buffer ) :: _ ->
                    "f32(" ++ buffer ++ "[gi]) / " ++ fixedScale

                [] ->
                    if majorKey == Just i then
                        "f32(seg) + 0.5"

                    else
                        "f32(m) + 0.5"
    in
    Stage.stages settings grid.width majorKey stages
        |> Result.map
            (\made ->
                pass Segments
                    "one thread per segment of the grid"
                    settings
                    paramWidth
                    stages
                    made
                    { input = [], grids = List.map (\( _, buffer ) -> Binding buffer ForGrid Read "array<i32>") grid.fields }
                    (List.concat
                        [ [ "  let seg = gid.x + META.segBase;"
                          , "  if (seg >= META.segEnd) { return; }"
                          ]
                        , made.atStart
                        , [ "  for (var m = META.minBase; m < META.minEnd; m += 1u) {"
                          , "    let gi = seg * META.minor + m;"
                          , "    st0(" ++ slotsOf grid.width slot ++ ");"
                          , "  }"
                          ]
                        , made.atEnd
                        ]
                    )
            )


{-| A pass from its stages. Its bindings are in the order a host fills
them: META, the input, the parameters if the pipeline has any, the grids
it reads, the overflow word if a stage has a list, and the sink's.
-}
pass : Over -> String -> Stage.Settings -> Int -> List FusedStage -> Stages -> { input : List Binding, grids : List Binding } -> List String -> Pass
pass over how settings paramWidth stages made own main =
    let
        bindings =
            List.concat
                [ [ meta ]
                , own.input
                , when (paramWidth > 0) [ Binding "P" ForParams Read "array<f32>" ]
                , own.grids
                , when made.overflows [ Binding "OVERFLOW" ForOverflow ReadWrite "atomic<u32>" ]
                , settings.sink.bindings
                ]

        names =
            if List.isEmpty stages then
                "(→)"

            else
                String.join " → " (List.map .name stages)
    in
    { name = names
    , over = over
    , bindings = bindings
    , wgsl = shader (names ++ ", " ++ how ++ " (generated from Nile IR)") bindings made main
    }


shader : String -> List Binding -> Stages -> List String -> String
shader title bindings made main =
    let
        declared i binding =
            "@group(0) @binding("
                ++ String.fromInt i
                ++ ") var<"
                ++ (case binding.access of
                        Uniform ->
                            "uniform"

                        Read ->
                            "storage, read"

                        ReadWrite ->
                            "storage, read_write"
                   )
                ++ "> "
                ++ binding.name
                ++ " : "
                ++ binding.wgslType
                ++ ";"
    in
    String.join "\n"
        (List.filter (\line -> line /= "")
            (List.concat
                [ [ "// " ++ title
                  , metaStruct
                  ]
                , List.indexedMap declared bindings
                , made.declarations
                , made.functions
                , [ "@compute @workgroup_size(" ++ String.fromInt Wgsl.workgroupSize ++ ")"
                  , "fn main(@builtin(global_invocation_id) gid : vec3<u32>) {"
                  ]
                , main
                , [ "}" ]
                ]
            )
        )
        ++ "\n"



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


when : Bool -> List a -> List a
when condition items =
    if condition then
        items

    else
        []


unique : List Int -> List Int
unique items =
    List.foldl
        (\item seen ->
            if List.member item seen then
                seen

            else
                item :: seen
        )
        []
        items

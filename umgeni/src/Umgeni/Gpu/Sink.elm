module Umgeni.Gpu.Sink exposing (Access(..), Binding, Role(..), Sink, appended, coverage, spans)

{-| Where a lowered pipeline's last `>>` goes. That is not the pipeline's
business but the host's, so the host chooses a sink and the lowering
writes the sink's WGSL where the last stage emits.

There are three. `coverage` takes tokens that start (x, y, c) and adds c
into the pixel (x, y) of an image. `spans` takes coverage spans (x, y, c, l)
and does the same for each pixel of the span. `appended` puts the tokens
one after another in a buffer, in whatever order the threads finish.

-}

import Umgeni.Gpu.Wgsl as Wgsl


{-| A buffer a shader reads or writes. A pass lists its bindings in order.
The shader declares each from the list and the host binds a buffer to each
by its role, so the two cannot disagree.
-}
type alias Binding =
    { name : String
    , role : Role
    , access : Access
    , wgslType : String
    }


type Role
    = ForMeta -- the token count, the grid's extents and the band being worked on
    | ForInput -- the tokens the host uploaded
    | ForParams -- the pipeline's parameters
    | ForGrid -- a cell for each key tuple
    | ForOverflow -- a word set when some thread's list of waiting tokens was full
    | ForSink -- the sink's own


type Access
    = Uniform
    | Read
    | ReadWrite


{-| A sink's buffers, and the WGSL that sends a token's values to them,
written at an indent. The WGSL may read `META`.
-}
type alias Sink =
    { bindings : List Binding
    , emit : String -> List String -> String
    }


{-| Coverage points (x, y, c, …), a pixel each, into a coverage image: the
grid's major key is the row and its minor key the column. A pixel holds at
most 1.
-}
coverage : Sink
coverage =
    { bindings = [ Binding "COV" ForSink ReadWrite "array<f32>" ]
    , emit =
        \indent values ->
            braced indent
                [ "let px = i32(floor(" ++ Wgsl.nth values 0 ++ "));"
                , "let py = i32(floor(" ++ Wgsl.nth values 1 ++ "));"
                , "if (px >= 0 && px < i32(META.minor) && py >= 0 && py < i32(META.major)) {"
                , "  let ci = u32(py) * META.minor + u32(px);"
                , "  COV[ci] = min(COV[ci] + " ++ Wgsl.nth values 2 ++ ", 1.0);"
                , "}"
                ]
    }


{-| Coverage spans (x, y, c, l) into a coverage image, each span's pixels
by a loop. gezira's ExpandSpans followed by `coverage` does the same in
Nile; this is kept to check that against.
-}
spans : Sink
spans =
    { bindings = [ Binding "COV" ForSink ReadWrite "array<f32>" ]
    , emit =
        \indent values ->
            braced indent
                [ "let sx = i32(floor(" ++ Wgsl.nth values 0 ++ "));"
                , "let sy = i32(floor(" ++ Wgsl.nth values 1 ++ "));"
                , "let sl = i32(round(" ++ Wgsl.nth values 3 ++ "));"
                , "for (var si = 0; si < sl; si += 1) {"
                , "  let px = sx + si;"
                , "  if (px >= 0 && px < i32(META.minor) && sy >= 0 && sy < i32(META.major)) {"
                , "    let ci = u32(sy) * META.minor + u32(px);"
                , "    COV[ci] = min(COV[ci] + " ++ Wgsl.nth values 2 ++ ", 1.0);"
                , "  }"
                , "}"
                ]
    }


{-| Tokens so many numbers wide, appended to OUT; COUNT says how many. The
order is the order threads finish in, so it is the CPU's output as a bag
and not as a list. When OUT is full the rest are dropped, and COUNT still
counts them.
-}
appended : Int -> Sink
appended width =
    let
        stride =
            String.fromInt width ++ "u"
    in
    { bindings =
        [ Binding "OUT" ForSink ReadWrite "array<f32>"
        , Binding "COUNT" ForSink ReadWrite "atomic<u32>"
        ]
    , emit =
        \indent values ->
            braced indent
                (List.concat
                    [ [ "let slot = atomicAdd(&COUNT, 1u);"
                      , "if ((slot + 1u) * " ++ stride ++ " <= arrayLength(&OUT)) {"
                      ]
                    , List.indexedMap (\i value -> "  OUT[slot * " ++ stride ++ " + " ++ String.fromInt i ++ "u] = " ++ value ++ ";") values
                    , [ "}" ]
                    ]
                )
    }


{-| Lines in braces of their own, at an indent: what a sink writes has
names (`px`, `slot`) that must not meet the kernel's.
-}
braced : String -> List String -> String
braced indent body =
    String.join "\n" ((indent ++ "{") :: List.map (\line -> indent ++ "  " ++ line) body ++ [ indent ++ "}" ])

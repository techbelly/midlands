module Umgeni.Gpu.Sink exposing (Access(..), Binding, Role(..), Sink, appended, coverage, spans)

import Umgeni.Gpu.Wgsl as Wgsl


type alias Binding =
    { name : String
    , role : Role
    , access : Access
    , wgslType : String
    }


type Role
    = ForMeta
    | ForInput
    | ForParams
    | ForGrid
    | ForOverflow
    | ForSink


type Access
    = Uniform
    | Read
    | ReadWrite


{-| Where a pipeline's last `>>` goes: its buffers, and `emit indent values`, WGSL that sends a token.
-}
type alias Sink =
    { bindings : List Binding
    , emit : String -> List String -> String
    }


{-| Adds the c of each token (x, y, c, …) into pixel (x, y) of a coverage image, to at most 1.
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


{-| Adds the c of each span (x, y, c, l) into each of its l pixels of a coverage image.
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


{-| Appends tokens so many numbers wide to OUT, in no order; COUNT counts them, those dropped too.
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


braced : String -> List String -> String
braced indent body =
    String.join "\n" ((indent ++ "{") :: List.map (\line -> indent ++ "  " ++ line) body ++ [ indent ++ "}" ])

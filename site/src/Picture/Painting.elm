module Picture.Painting exposing (Glyph, Painting, Stage, View, encode, gradientsInNile, of_, reads, textureInNile)

{-| How each shape of a picture is painted: the stream it starts as, and
the Nile processes that stream goes through, by name, to come out as
pixels with their colours.

A gradient has no process of its own to go through until the page writes
one. `gradientsInNile` is that: a texture in Nile for each gradient the
file has, to be compiled with gezira.

-}

import Dict
import Figure.Number exposing (decimal)
import Json.Encode as E
import Picture.Path as Path
import Picture.Scene exposing (Cap(..), Color, Gradient, Join(..), Outline(..), Paint(..), Reach(..), Scene, Shape, Stroke, Words)


{-| The picture's size in pixels, and how many pixels one of the drawing's
units is.
-}
type alias View =
    { width : Int
    , height : Int
    , scale : Float
    }


{-| One painting of a shape: its inside, or the line along its edge.
The stream's parts each go through the `each` stages by themselves, and
then all together through the `then` stages.
-}
type alias Painting =
    { what : String -- "its inside", "its edge"
    , starts : String -- what the stream's tokens are to begin with
    , parts : List (List (List Float))
    , each : List Stage
    , then_ : List Stage
    }


type alias Stage =
    { process : String -- the Nile process, by name
    , params : E.Value
    , written : String -- as Nile would write the stage in a pipeline
    , gives : String -- what its tokens are
    }


{-| A letter's outline as a font gives it: quadratic Béziers in ems, down
from the top of the line, and how far the pen moves on.
-}
type alias Glyph =
    { advance : Float
    , beziers : List (List Float)
    }


{-| The Nile definitions a reader would want beside a stage, by name: its
own, and where that is only a join of others, theirs.
-}
reads : Stage -> List String
reads stage =
    case stage.process of
        "ShapeCubics" ->
            [ "ShapeCubics", "PathCubics" ]

        "SpansInRows" ->
            [ "CombineEdgeSamples" ]

        "PaintSpans" ->
            [ "PaintSpans", "ExpandSpans", "ColorPoints" ]

        process ->
            if stage.gives == "pixels" then
                -- a texture this page wrote: PaintSky is ApplyTexture (Sky (V))
                [ String.dropLeft 5 process, "ApplyTexture", "ExpandSpans" ]

            else
                [ process ]


encode : Painting -> E.Value
encode painting =
    let
        stage one =
            E.object [ ( "process", E.string one.process ), ( "params", one.params ) ]
    in
    E.object
        [ ( "parts", E.list (E.list (E.list E.float)) painting.parts )
        , ( "each", E.list stage painting.each )
        , ( "then", E.list stage painting.then_ )
        ]



-- A SHAPE'S PAINTINGS


{-| A shape's inside is painted first and its edge over it. Text needs its
letters' outlines, which the page has to ask for.
-}
of_ : View -> { ascent : Float, glyphs : List Glyph } -> Shape -> List Painting
of_ view font shape =
    case shape.outline of
        Path commands ->
            List.filterMap identity
                [ Maybe.map (inside view commands) shape.fill
                , Maybe.map (edge view commands) shape.stroke
                ]

        Text words ->
            List.filterMap identity [ Maybe.map (letters view font words) shape.fill ]


inside : View -> List Path.Command -> Paint -> Painting
inside view commands paint =
    { what = "its inside"
    , starts = "path commands"
    , parts = [ List.map Path.token commands ]
    , each = []
    , then_ = [ cubics 1, transformCubics view, flattenCubics ] ++ filled view paint
    }


{-| The outline of a line is a shape, filled like any other. gezira's
stroker takes a join as a mitre's limit, or less than 0 for round, and a
cap as how far past the end to go in half widths, or less than 0 for round.
-}
edge : View -> List Path.Command -> Stroke -> Painting
edge view commands stroke =
    let
        width =
            stroke.width * view.scale

        join =
            case stroke.join of
                RoundJoin ->
                    -1

                MiterJoin ->
                    4

        cap =
            case stroke.cap of
                RoundCap ->
                    -1

                ButtCap ->
                    0

                SquareCap ->
                    1
    in
    { what = "its edge"
    , starts = "path commands"
    , parts = List.map (List.map Path.token) (Path.subpaths commands)
    , each =
        [ cubics 0
        , transformCubics view
        , flattenCubics
        , { process = "StrokeBezierPath"
          , params = E.object [ ( "w", E.float width ), ( "l", E.float join ), ( "c", E.float cap ) ]
          , written = "StrokeBezierPath (" ++ decimal 1 width ++ ", " ++ decimal 0 join ++ ", " ++ decimal 0 cap ++ ")"
          , gives = "Béziers"
          }
        ]
    , then_ = filled view stroke.paint
    }


{-| Text is its letters' outlines, each put at its place on the line. A
font's outlines are quadratic Béziers, which is what gezira draws, so they
need no flattening.
-}
letters : View -> { ascent : Float, glyphs : List Glyph } -> Words -> Paint -> Painting
letters view font words paint =
    let
        placed glyph ( pen, sofar ) =
            ( pen + glyph.advance, sofar ++ List.map (at pen) glyph.beziers )

        at pen bezier =
            List.indexedMap
                (\i ordinate ->
                    if modBy 2 i == 0 then
                        words.at.x + words.size * (pen + ordinate)

                    else
                        words.at.y + words.size * (ordinate - font.ascent)
                )
                bezier
    in
    { what = "its letters"
    , starts = "Béziers"
    , parts = [ Tuple.second (List.foldl placed ( 0, [] ) font.glyphs) ]
    , each = []
    , then_ =
        { process = "TransformBeziers", params = E.object [ ( "M", matrix view ) ], written = "TransformBeziers (V)", gives = "Béziers" }
            :: filled view paint
    }


{-| Béziers to pixels: clipped to the picture, cut into edge samples by
pixel, sorted into rows and added up along each row, and each pixel
coloured. The middle two are gezira's Rasterize, in two steps.
-}
filled : View -> Paint -> List Stage
filled view paint =
    [ { process = "ClipBeziers"
      , params = E.object [ ( "min", E.list E.float [ 0, 0 ] ), ( "max", E.list E.float [ toFloat view.width, toFloat view.height ] ) ]
      , written = "ClipBeziers (min, max)"
      , gives = "Béziers"
      }
    , { process = "DecomposeBeziers", params = E.list E.float [], written = "DecomposeBeziers", gives = "edge samples" }
    , { process = "SpansInRows", params = E.list E.float [], written = "SortBy (@x) → SortBy (@y) → CombineEdgeSamples", gives = "spans" }
    , coloured view paint
    ]


coloured : View -> Paint -> Stage
coloured view paint =
    case paint of
        Flat color ->
            { process = "PaintSpans"
            , params = E.object [ ( "C", E.list E.float [ color.alpha, color.red, color.green, color.blue ] ) ]
            , written = "PaintSpans (" ++ colorInNile color ++ ")"
            , gives = "pixels"
            }

        Graded name ->
            { process = "Paint" ++ processName name
            , params = E.object [ ( "V", matrix view ) ]
            , written = "ApplyTexture (" ++ processName name ++ " (V))"
            , gives = "pixels"
            }


cubics : Float -> Stage
cubics closeAll =
    { process = "ShapeCubics"
    , params = E.object [ ( "closeAll", E.float closeAll ) ]
    , written = "ShapeCubics (" ++ decimal 0 closeAll ++ ")"
    , gives = "cubics"
    }


transformCubics : View -> Stage
transformCubics view =
    { process = "TransformCubics", params = E.object [ ( "M", matrix view ) ], written = "TransformCubics (V)", gives = "cubics" }


flattenCubics : Stage
flattenCubics =
    { process = "FlattenCubics", params = E.list E.float [], written = "FlattenCubics", gives = "Béziers" }


{-| The view as gezira's Matrix: the drawing's units to pixels.
-}
matrix : View -> E.Value
matrix view =
    E.list E.float [ view.scale, 0, 0, view.scale, 0, 0 ]



-- GRADIENTS, WRITTEN IN NILE


{-| A texture for each of the file's gradients, and the pipeline that
paints spans with it.
-}
gradientsInNile : Scene -> String
gradientsInNile scene =
    Dict.toList scene.gradients
        |> List.map (\( name, gradient ) -> textureInNile name gradient ++ "\n\n" ++ paintInNile name)
        |> String.join "\n\n"


{-| A gradient as gezira has them: how far along a pixel is, from 0 to 1,
and then the colour at that far along, each stretch between two stops a
ColorSpan. The pixel is taken back to the drawing's units first (⁻¹ V),
since that is where the file says the gradient lies.
-}
textureInNile : String -> Gradient -> String
textureInNile name gradient =
    let
        along =
            case gradient.reach of
                Along from to ->
                    "LinearGradient (" ++ pointInNile from ++ ", " ++ pointInNile to ++ ")"

                Around centre radius ->
                    "RadialGradient (" ++ pointInNile centre ++ ", " ++ real radius ++ ")"
    in
    String.join "\n"
        [ processName name ++ " (V : Matrix) : Texture"
        , "    ⇒ TransformPoints (⁻¹ V) → " ++ along ++ " → PadGradient →"
        , "      ApplyColorSpans (" ++ String.join " →\n                       " (stretches gradient.stops) ++ ")"
        ]


paintInNile : String -> String
paintInNile name =
    String.join "\n"
        [ "Paint" ++ processName name ++ " (V : Matrix) : CoverageSpan >> (Color, CoveragePoint)"
        , "    ⇒ ApplyTexture (" ++ processName name ++ " (V))"
        ]


{-| A ColorSpan for each two stops next to each other, as long as they are
apart. Before the first stop and after the last the colour stays as it is,
which the first stretch says if the first stop is not at 0.
-}
stretches : List ( Float, Color ) -> List String
stretches stops =
    let
        fromZero =
            case stops of
                ( at, color ) :: _ ->
                    if at > 0 then
                        ( 0, color ) :: stops

                    else
                        stops

                [] ->
                    []

        stretch ( from, first ) ( to, second ) =
            "ColorSpan (" ++ colorInNile first ++ ", " ++ colorInNile second ++ ", " ++ real (max 0.0001 (to - from)) ++ ")"
    in
    List.map2 stretch fromZero (List.drop 1 fromZero)


{-| A file's name for a gradient as a Nile process's name: letters and
digits, the first a capital.
-}
processName : String -> String
processName name =
    let
        kept =
            String.filter Char.isAlphaNum name
    in
    String.toUpper (String.left 1 kept) ++ String.dropLeft 1 kept


colorInNile : Color -> String
colorInNile color =
    "(" ++ String.join ", " (List.map real [ color.alpha, color.red, color.green, color.blue ]) ++ ")"


pointInNile : { x : Float, y : Float } -> String
pointInNile point =
    "(" ++ real point.x ++ ", " ++ real point.y ++ ")"


{-| A number as Nile reads one: no more than three places, and none that
are not needed.
-}
real : Float -> String
real value =
    let
        thousandths =
            round (value * 1000)

        whole =
            abs thousandths // 1000

        places =
            String.padLeft 3 '0' (String.fromInt (modBy 1000 (abs thousandths)))

        trimmed =
            if String.endsWith "00" places then
                String.left 1 places

            else if String.endsWith "0" places then
                String.left 2 places

            else
                places

        sign =
            if thousandths < 0 then
                "-"

            else
                ""
    in
    if modBy 1000 (abs thousandths) == 0 then
        sign ++ String.fromInt whole

    else
        sign ++ String.fromInt whole ++ "." ++ trimmed

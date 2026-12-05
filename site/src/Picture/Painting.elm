module Picture.Painting exposing (Ends(..), Extent, Font, Glyph, Painting, Stage(..), Token, Tokens(..), encode, gives, mixing, noFont, noun, paintings, reads, stages, written)

{-| How each shape of a picture is painted: the stream it starts as, and
the stages that stream goes through to come out as pixels with their
colours. Every stage is a Nile process, gezira's or roda's or one of the
few this page adds, and is run by name.
-}

import Json.Encode as E
import Picture.Path as Path
import Picture.Scene exposing (Cap(..), Color, Join(..), Outline(..), Paint(..), Shape, Stroke, Words)
import Picture.Texture as Texture


{-| The picture in pixels, and how many pixels one of the drawing's units is.
-}
type alias Extent =
    { width : Int
    , height : Int
    , perUnit : Float
    }


type alias Token =
    List Float


{-| One painting of a shape: its inside, the line along its edge, or its
letters. The stream starts in parts, each of which goes through the `each`
stages by itself, and then they go through the `together` stages as one.
(Only a line has stages of its own for each part: gezira's stroker caps a
line where its stream ends, so each stretch of the line is a stream.)
-}
type alias Painting =
    { what : String
    , starts : Tokens
    , parts : List (List Token)
    , each : List Stage
    , together : List Stage
    }


{-| A painting's stages in the order its stream meets them.
-}
stages : Painting -> List Stage
stages painting =
    painting.each ++ painting.together


type Stage
    = ShapeCubics Ends
    | TransformCubics
    | FlattenCubics
    | StrokeBezierPath { width : Float, join : Float, cap : Float }
    | TransformBeziers
    | ClipBeziers
    | DecomposeBeziers
    | SpansInRows
    | PaintSpans Color
    | ApplyTexture String -- the texture this page wrote for the gradient of this name


{-| Whether a path's stretches are closed before they become cubics: they
are for a shape's inside, and are left as drawn for a line.
-}
type Ends
    = Closed
    | AsDrawn


{-| What a stream's tokens are.
-}
type Tokens
    = PathCommands
    | Cubics
    | Beziers
    | EdgeSamples
    | Spans
    | Pixels


{-| A font's letters for a line of text: how far down the baseline is from
the top of the line, in ems, and each letter's outline.
-}
type alias Font =
    { ascent : Float
    , glyphs : List Glyph
    }


{-| A letter's outline as a font gives it: quadratic Béziers in ems, down
from the top of the line, and how far the pen moves on.
-}
type alias Glyph =
    { advance : Float
    , beziers : List Token
    }


{-| What text is painted with until its font has been read: nothing.
-}
noFont : Font
noFont =
    { ascent = 0, glyphs = [] }



-- A SHAPE'S PAINTINGS


{-| A shape's inside is painted first and its edge over it.
-}
paintings : Extent -> Font -> Shape -> List Painting
paintings extent font shape =
    case shape.outline of
        Path commands ->
            List.filterMap identity
                [ Maybe.map (inside commands) shape.fill
                , Maybe.map (edge extent commands) shape.stroke
                ]

        Text words ->
            List.filterMap identity [ Maybe.map (letters font words) shape.fill ]


inside : List Path.Command -> Paint -> Painting
inside commands paint =
    { what = "its inside"
    , starts = PathCommands
    , parts = [ List.map Path.token commands ]
    , each = []
    , together = [ ShapeCubics Closed, TransformCubics, FlattenCubics ] ++ filled paint
    }


{-| The outline of a line is a shape, filled like any other. gezira's
stroker takes a join as a mitre's limit, or less than 0 for round, and a
cap as how far past the end to go in half widths, or less than 0 for round.
-}
edge : Extent -> List Path.Command -> Stroke -> Painting
edge extent commands stroke =
    let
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
    , starts = PathCommands
    , parts = List.map (List.map Path.token) (Path.stretches commands)
    , each =
        [ ShapeCubics AsDrawn
        , TransformCubics
        , FlattenCubics
        , StrokeBezierPath { width = stroke.width * extent.perUnit, join = join, cap = cap }
        ]
    , together = filled stroke.paint
    }


{-| Text is its letters' outlines, each put at its place on the line. A
font's outlines are quadratic Béziers, which are what gezira draws, so
there is nothing to flatten.
-}
letters : Font -> Words -> Paint -> Painting
letters font words paint =
    let
        placed glyph ( pen, sofar ) =
            ( pen + glyph.advance, sofar ++ List.map (at pen) glyph.beziers )

        -- a Bézier's numbers are x and y by turns
        at pen bezier =
            List.indexedMap
                (\place em ->
                    if modBy 2 place == 0 then
                        words.at.x + words.size * (pen + em)

                    else
                        words.at.y + words.size * (em - font.ascent)
                )
                bezier
    in
    { what = "its letters"
    , starts = Beziers
    , parts = [ Tuple.second (List.foldl placed ( 0, [] ) font.glyphs) ]
    , each = []
    , together = TransformBeziers :: filled paint
    }


{-| Béziers to pixels: clipped to the picture, cut into edge samples by
pixel, sorted into rows and added up along each row, and each pixel
coloured. The middle two are gezira's Rasterize, in two steps.
-}
filled : Paint -> List Stage
filled paint =
    [ ClipBeziers
    , DecomposeBeziers
    , SpansInRows
    , case paint of
        Flat color ->
            PaintSpans color

        Graded name ->
            ApplyTexture name
    ]



-- A STAGE, EACH WAY IT IS WANTED


{-| A stage as Nile would write it in a pipeline. V is the view: the map
from the drawing's units to pixels.
-}
written : Stage -> String
written stage =
    case stage of
        ShapeCubics Closed ->
            "ShapeCubics (1)"

        ShapeCubics AsDrawn ->
            "ShapeCubics (0)"

        TransformCubics ->
            "TransformCubics (V)"

        FlattenCubics ->
            "FlattenCubics"

        StrokeBezierPath line ->
            "StrokeBezierPath (" ++ String.join ", " (List.map Texture.real [ line.width, line.join, line.cap ]) ++ ")"

        TransformBeziers ->
            "TransformBeziers (V)"

        ClipBeziers ->
            "ClipBeziers (min, max)"

        DecomposeBeziers ->
            "DecomposeBeziers"

        SpansInRows ->
            "SortBy (@x) → SortBy (@y) → CombineEdgeSamples"

        PaintSpans color ->
            "PaintSpans (" ++ Texture.color color ++ ")"

        ApplyTexture name ->
            "ApplyTexture (" ++ Texture.named name ++ " (V))"


{-| What comes out of a stage.
-}
gives : Stage -> Tokens
gives stage =
    case stage of
        ShapeCubics _ ->
            Cubics

        TransformCubics ->
            Cubics

        FlattenCubics ->
            Beziers

        StrokeBezierPath _ ->
            Beziers

        TransformBeziers ->
            Beziers

        ClipBeziers ->
            Beziers

        DecomposeBeziers ->
            EdgeSamples

        SpansInRows ->
            Spans

        PaintSpans _ ->
            Pixels

        ApplyTexture _ ->
            Pixels


noun : Tokens -> String
noun tokens =
    case tokens of
        PathCommands ->
            "path commands"

        Cubics ->
            "cubics"

        Beziers ->
            "Béziers"

        EdgeSamples ->
            "edge samples"

        Spans ->
            "spans"

        Pixels ->
            "pixels"


{-| The Nile definitions a reader would want beside a stage, by name: its
own, and where that is only other processes joined, theirs.
-}
reads : Stage -> List String
reads stage =
    case stage of
        ShapeCubics _ ->
            [ "ShapeCubics", "PathCubics" ]

        TransformCubics ->
            [ "TransformCubics" ]

        FlattenCubics ->
            [ "FlattenCubics" ]

        StrokeBezierPath _ ->
            [ "StrokeBezierPath" ]

        TransformBeziers ->
            [ "TransformBeziers" ]

        ClipBeziers ->
            [ "ClipBeziers" ]

        DecomposeBeziers ->
            [ "DecomposeBeziers" ]

        SpansInRows ->
            [ "CombineEdgeSamples" ]

        PaintSpans _ ->
            [ "PaintSpans", "ExpandSpans", "ColorPoints" ]

        ApplyTexture name ->
            [ Texture.named name, "ApplyTexture", "ExpandSpans" ]


{-| What a shape's paintings come to, as the host is asked to run it: the
pixels of all of them, one painting after another, each taken as its colour
at the strength it covers its pixel with, and laid over what that pixel
holds (roda/over.nl).
-}
mixing : E.Value
mixing =
    E.list (\process -> ask process []) [ "Covered", "MixPixels" ]


{-| A process the host is asked to run: its name, and its parameters by
theirs.
-}
ask : String -> List ( String, E.Value ) -> E.Value
ask process params =
    E.object [ ( "process", E.string process ), ( "params", E.object params ) ]


{-| A stage as the host is asked to run it.
-}
encode : Extent -> Stage -> E.Value
encode extent stage =
    let
        view =
            E.list E.float [ extent.perUnit, 0, 0, extent.perUnit, 0, 0 ]

        point x y =
            E.list E.float [ x, y ]
    in
    case stage of
        ShapeCubics Closed ->
            ask "ShapeCubics" [ ( "closeAll", E.float 1 ) ]

        ShapeCubics AsDrawn ->
            ask "ShapeCubics" [ ( "closeAll", E.float 0 ) ]

        TransformCubics ->
            ask "TransformCubics" [ ( "M", view ) ]

        FlattenCubics ->
            ask "FlattenCubics" []

        StrokeBezierPath line ->
            ask "StrokeBezierPath" [ ( "w", E.float line.width ), ( "l", E.float line.join ), ( "c", E.float line.cap ) ]

        TransformBeziers ->
            ask "TransformBeziers" [ ( "M", view ) ]

        ClipBeziers ->
            ask "ClipBeziers" [ ( "min", point 0 0 ), ( "max", point (toFloat extent.width) (toFloat extent.height) ) ]

        DecomposeBeziers ->
            ask "DecomposeBeziers" []

        SpansInRows ->
            ask "SpansInRows" []

        PaintSpans color ->
            ask "PaintSpans" [ ( "C", E.list E.float [ color.alpha, color.red, color.green, color.blue ] ) ]

        ApplyTexture name ->
            ask (Texture.painting name) [ ( "V", view ) ]

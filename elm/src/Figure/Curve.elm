module Figure.Curve exposing (Curve, Handle(..), Msg, Span, area, beziers, covered, covers, grid, handles, outline, side, span, start, update)

{-| The shape several pages draw: a quadratic Bézier and the straight line
back to its start, on a small grid of pixels, with its three points to
drag. And the pieces of its picture.
-}

import Figure.Drag as Drag exposing (Drag, Point)
import Svg exposing (Svg)
import Svg.Attributes as SA
import Umgeni.Run exposing (Token)


{-| A quadratic Bézier, in pixels: it starts at a, ends at c, and is pulled
towards b.
-}
type alias Curve =
    { a : Point
    , b : Point
    , c : Point
    }


type Handle
    = A
    | B
    | C


type alias Msg =
    Drag.Msg Handle


{-| So many pixels of one row, from the one whose centre is (x, y)
rightwards, each covered this much (0 to 1).
-}
type alias Span =
    { x : Float
    , y : Float
    , coverage : Float
    , length : Float
    }


{-| The picture is this many pixels each way.
-}
side : Float
side =
    24


start : Curve
start =
    { a = Point 3.25 18.5, b = Point 10.5 1.5, c = Point 20.75 16.25 }


{-| The curve and the drag after a message: a held point follows the
pointer, and stays in the picture.
-}
update : Msg -> ( Curve, Drag Handle ) -> ( Curve, Drag Handle )
update msg ( curve, drag ) =
    let
        ( dragNow, moved ) =
            Drag.update { width = side, at = \which -> point which curve } msg drag
    in
    ( case moved of
        Just ( which, to ) ->
            put which { x = clamp 0 side to.x, y = clamp 0 side to.y } curve

        Nothing ->
            curve
    , dragNow
    )


point : Handle -> Curve -> Point
point which curve =
    case which of
        A ->
            curve.a

        B ->
            curve.b

        C ->
            curve.c


put : Handle -> Point -> Curve -> Curve
put which p curve =
    case which of
        A ->
            { curve | a = p }

        B ->
            { curve | b = p }

        C ->
            { curve | c = p }


{-| The area between the curve and the line back, as the curve's formula
has it: a third of |AB × AC|.
-}
area : Curve -> Float
area { a, b, c } =
    abs ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 3


{-| A span that covers nothing is not drawn.
-}
covers : Span -> Bool
covers s =
    s.coverage > 0 && s.length > 0



-- THE PICTURE'S PIECES


{-| A span's pixels, as dark as they are covered.
-}
covered : Span -> Svg msg
covered s =
    Svg.rect
        [ SA.class "covered"
        , SA.x (String.fromFloat (s.x - 0.5))
        , SA.y (String.fromFloat (s.y - 0.5))
        , SA.width (String.fromFloat s.length)
        , SA.height "1"
        , SA.fillOpacity (String.fromFloat s.coverage)
        ]
        []


{-| The pixels' edges.
-}
grid : Svg msg
grid =
    let
        line i =
            "M0 " ++ String.fromInt i ++ "H" ++ String.fromFloat side ++ "M" ++ String.fromInt i ++ " 0V" ++ String.fromFloat side
    in
    Svg.path [ SA.class "grid", SA.d (String.concat (List.map line (List.range 0 (round side)))) ] []


{-| The curve as the browser draws it, the line back, and the lines to the
point that pulls it.
-}
outline : Curve -> Svg msg
outline { a, b, c } =
    Svg.g []
        [ Svg.path [ SA.class "controls", SA.d ("M" ++ at a ++ "L" ++ at b ++ "L" ++ at c) ] []
        , Svg.path [ SA.class "outline", SA.d ("M" ++ at a ++ "Q" ++ at b ++ " " ++ at c ++ "Z") ] []
        ]


{-| The three points, to be taken and dragged.
-}
handles : Curve -> Svg Msg
handles curve =
    Svg.g [] [ handle A "A" curve.a, handle B "B" curve.b, handle C "C" curve.c ]


handle : Handle -> String -> Point -> Svg Msg
handle which name p =
    Svg.g (SA.class "handle" :: Drag.handle which)
        [ Svg.circle [ SA.cx (String.fromFloat p.x), SA.cy (String.fromFloat p.y), SA.r "0.45" ] []
        , Svg.text_ [ SA.x (String.fromFloat (p.x + 0.7)), SA.y (String.fromFloat (p.y - 0.5)) ] [ Svg.text name ]
        ]


at : Point -> String
at p =
    String.fromFloat p.x ++ " " ++ String.fromFloat p.y



-- DECODE / ENCODE


{-| The shape as a rasterizer reads it: two Béziers, the curve and the
line back (a Bézier whose middle point is half way along it).
-}
beziers : Curve -> List Token
beziers { a, b, c } =
    [ [ a.x, a.y, b.x, b.y, c.x, c.y ]
    , [ c.x, c.y, (a.x + c.x) / 2, (a.y + c.y) / 2, a.x, a.y ]
    ]


{-| A CoverageSpan token: x, y, c, l.
-}
span : Token -> Maybe Span
span token =
    case token of
        [ x, y, coverage, length ] ->
            Just (Span x y coverage length)

        _ ->
            Nothing

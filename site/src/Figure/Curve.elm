module Figure.Curve exposing (Curve, Handle(..), Msg, Span, Tint(..), area, beziers, bySign, covered, covers, grid, handles, name, outline, picture, pixel, point, put, shape, side, span, start, update)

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


{-| What a pixel is filled with: the picture's ink, or one of two colours
for a number above zero and a number below.
-}
type Tint
    = Covered
    | Plus
    | Minus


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


{-| One of a curve's three points.
-}
point : Handle -> Curve -> Point
point which curve =
    case which of
        A ->
            curve.a

        B ->
            curve.b

        C ->
            curve.c


{-| The curve with one of its points put somewhere else.
-}
put : Handle -> Point -> Curve -> Curve
put which p curve =
    case which of
        A ->
            { curve | a = p }

        B ->
            { curve | b = p }

        C ->
            { curve | c = p }


{-| What a point is called.
-}
name : Handle -> String
name which =
    case which of
        A ->
            "A"

        B ->
            "B"

        C ->
            "C"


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


{-| The picture: these, drawn one over another on a square of as many
units each way as there are pixels.
-}
picture : List (Svg msg) -> Svg msg
picture drawn =
    Svg.svg [ SA.class "pixels", SA.viewBox ("0 0 " ++ String.fromFloat side ++ " " ++ String.fromFloat side) ] drawn


{-| A span's pixels, as dark as they are covered.
-}
covered : Span -> Svg msg
covered s =
    filled Covered { left = s.x - 0.5, top = s.y - 0.5, width = s.length } s.coverage


{-| The pixel in a column and a row, filled so strongly (0 to 1).
-}
pixel : Tint -> ( Int, Int ) -> Float -> Svg msg
pixel tint ( column, row ) strength =
    filled tint { left = toFloat column, top = toFloat row, width = 1 } strength


filled : Tint -> { left : Float, top : Float, width : Float } -> Float -> Svg msg
filled tint pixels strength =
    Svg.rect
        [ SA.class (classOf tint)
        , SA.x (String.fromFloat pixels.left)
        , SA.y (String.fromFloat pixels.top)
        , SA.width (String.fromFloat pixels.width)
        , SA.height "1"
        , SA.fillOpacity (String.fromFloat strength)
        ]
        []


{-| The stylesheet's name for a tint.
-}
classOf : Tint -> String
classOf tint =
    case tint of
        Covered ->
            "covered"

        Plus ->
            "plus"

        Minus ->
            "minus"


{-| The tint for a number that may be above zero or below it.
-}
bySign : Float -> Tint
bySign number =
    if number < 0 then
        Minus

    else
        Plus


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
outline curve =
    Svg.g []
        [ Svg.path [ SA.class "controls", SA.d ("M" ++ at curve.a ++ "L" ++ at curve.b ++ "L" ++ at curve.c) ] []
        , shape [ SA.class "outline" ] curve
        ]


{-| A curve and the line back, as the browser draws them.
-}
shape : List (Svg.Attribute msg) -> Curve -> Svg msg
shape attributes curve =
    Svg.path (attributes ++ [ SA.d ("M" ++ at curve.a ++ "Q" ++ at curve.b ++ " " ++ at curve.c ++ "Z") ]) []


{-| The three points, to be taken and dragged.
-}
handles : Curve -> Svg Msg
handles curve =
    Svg.g [] [ handle A curve.a, handle B curve.b, handle C curve.c ]


handle : Handle -> Point -> Svg Msg
handle which p =
    Svg.g (SA.class "handle" :: Drag.handle which)
        [ Svg.circle [ SA.cx (String.fromFloat p.x), SA.cy (String.fromFloat p.y), SA.r "0.45" ] []
        , Svg.text_ [ SA.x (String.fromFloat (p.x + 0.7)), SA.y (String.fromFloat (p.y - 0.5)) ] [ Svg.text (name which) ]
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

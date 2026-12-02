module Page.Derivative exposing (main)

{-| A rasterizer's derivative, which nobody wrote.

The rasterizers are compiled here as their own derivative in six
directions, one for each coordinate of the curve's three points
(Umgeni.Pass.Derivative). Run over the shape, they give each span's
coverage and, with it, how that coverage changes as each point moves. The
picture shows one of the six: pixels that would gain cover in one colour,
pixels that would lose it in the other.

With a slope for every point, the curve can go downhill. `Find` moves the
points, a little at a time, towards whatever makes its picture more like
the grey shape's.

-}

import Browser
import Browser.Events
import Dict exposing (Dict)
import Figure.Curve as Curve exposing (Curve, Handle)
import Figure.Drag as Drag exposing (Drag, Point)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Svg exposing (Svg)
import Svg.Attributes as SA
import Umgeni.Compile as Compile
import Umgeni.Ir as Ir
import Umgeni.Run exposing (Token)



-- ENTRY POINT


main : Program Flags Model Msg
main =
    Browser.element
        { init = \flags -> ( init flags, Cmd.none )
        , update = \msg model -> ( update msg model, Cmd.none )
        , subscriptions = subscriptions
        , view = view
        }


init : Flags -> Model
init flags =
    { derivative =
        Compile.library { defaults | directions = List.length directions } flags.mooi flags.nile
            |> Result.map .ir
    , curve = Curve.start
    , drag = Drag.none
    , rasterizer = Exact
    , direction = 2
    , finding = Nothing
    }


defaults : Compile.Options
defaults =
    Compile.defaults


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Sub.map Dragged (Drag.subscriptions model.drag)
        , case model.finding of
            Just _ ->
                Browser.Events.onAnimationFrame (\_ -> Stepped)

            Nothing ->
                Sub.none
        ]



-- TYPES


type alias Model =
    { derivative : Result String Ir.Module -- the library as its own derivative, compiled once
    , curve : Curve
    , drag : Drag Handle
    , rasterizer : Rasterizer
    , direction : Int -- which of the six directions the picture shows
    , finding : Maybe Descent -- going downhill towards the grey shape, if it is
    }


type Rasterizer
    = Exact -- roda's: a curve cut where it meets the pixel grid, each piece the area under the curve itself
    | Gezira -- gezira's: a cut moved onto the grid when it is near, each piece a straight line


{-| How far the points move at a step, and how unlike the grey shape's
picture this one was at the last.
-}
type alias Descent =
    { stride : Float
    , unlike : Float
    }


type Msg
    = Dragged Curve.Msg
    | Chose Rasterizer
    | Pointed Int
    | Find
    | Stepped


{-| A pixel: how covered it is, and how that changes as each of the six
coordinates grows.
-}
type alias Pixel =
    { coverage : Float
    , slopes : List Float
    }


type alias Picture =
    Dict ( Int, Int ) Pixel



-- LOGIC


{-| The six directions: each coordinate of each point, as the tokens have
them.
-}
directions : List String
directions =
    [ "A →", "A ↓", "B →", "B ↓", "C →", "C ↓" ]


{-| The shape the curve can be sent to find.
-}
target : Curve
target =
    { a = Point 8 20.5, b = Point 4.5 5, c = Point 20 9 }


process : Rasterizer -> String
process rasterizer =
    case rasterizer of
        Exact ->
            "RasterizeExact"

        Gezira ->
            "Rasterize"


update : Msg -> Model -> Model
update msg model =
    case msg of
        Dragged dragged ->
            let
                ( curve, drag ) =
                    Curve.update dragged ( model.curve, model.drag )
            in
            { model | curve = curve, drag = drag, finding = Nothing }

        Chose rasterizer ->
            { model | rasterizer = rasterizer }

        Pointed direction ->
            { model | direction = direction }

        Find ->
            { model
                | finding =
                    case model.finding of
                        Just _ ->
                            Nothing

                        Nothing ->
                            Just { stride = 0.3, unlike = 1 / 0 }
            }

        Stepped ->
            case ( model.finding, model.derivative ) of
                ( Just descent, Ok library ) ->
                    step library descent model

                _ ->
                    model


{-| The picture of a shape with its slopes: the derivative library run over
its two Béziers, and the spans laid out pixel by pixel.
-}
picture : Ir.Module -> Rasterizer -> Curve -> Result String Picture
picture library rasterizer curve =
    Umgeni.Run.run library (process rasterizer) [] (beziers curve)
        |> Result.map (List.concatMap pixels >> Dict.fromList)


{-| One step downhill. The slope of the unlikeness along each coordinate is
twice the difference at each pixel times that pixel's slope, added up; the
points move a stride against it. A stride that made things worse was too
long: the next is half of it, and when strides are too short to matter the
curve has arrived.
-}
step : Ir.Module -> Descent -> Model -> Model
step library descent model =
    case ( picture library model.rasterizer model.curve, picture library model.rasterizer target ) of
        ( Ok mine, Ok wanted ) ->
            let
                unlike =
                    unlikeness mine wanted

                stride =
                    if unlike > descent.unlike then
                        descent.stride / 2

                    else
                        descent.stride

                downhill =
                    List.map negate (slopeOfUnlikeness mine wanted)

                length =
                    sqrt (List.sum (List.map (\g -> g * g) downhill))
            in
            if stride < 0.004 || length == 0 then
                { model | finding = Nothing }

            else
                { model
                    | curve = moved (List.map (\g -> stride * g / length) downhill) model.curve
                    , finding = Just { stride = stride, unlike = unlike }
                }

        _ ->
            { model | finding = Nothing }


{-| How unlike two pictures are: the differences in coverage, squared and
added up.
-}
unlikeness : Picture -> Picture -> Float
unlikeness mine wanted =
    Dict.merge
        (\_ p total -> total + p.coverage ^ 2)
        (\_ p q total -> total + (p.coverage - q.coverage) ^ 2)
        (\_ q total -> total + q.coverage ^ 2)
        mine
        wanted
        0


slopeOfUnlikeness : Picture -> Picture -> List Float
slopeOfUnlikeness mine wanted =
    Dict.foldl
        (\at p total ->
            let
                difference =
                    p.coverage - Maybe.withDefault 0 (Maybe.map .coverage (Dict.get at wanted))
            in
            List.map2 (\sum slope -> sum + 2 * difference * slope) total p.slopes
        )
        (List.map (always 0) directions)
        mine


moved : List Float -> Curve -> Curve
moved by { a, b, c } =
    case by of
        [ ax, ay, bx, by_, cx, cy ] ->
            { a = within (Point (a.x + ax) (a.y + ay)), b = within (Point (b.x + bx) (b.y + by_)), c = within (Point (c.x + cx) (c.y + cy)) }

        _ ->
            { a = a, b = b, c = c }


within : Point -> Point
within p =
    { x = clamp 0 Curve.side p.x, y = clamp 0 Curve.side p.y }


{-| The area covered and how it changes along a direction, by the pixels:
each pixel's, added up.
-}
areaByPixels : Int -> Picture -> ( Float, Float )
areaByPixels direction pic =
    Dict.foldl (\_ p ( area, changing ) -> ( area + p.coverage, changing + nth direction p.slopes )) ( 0, 0 ) pic


{-| How the area changes along a direction, by the curve's formula: the
area is a third of |AB × AC|, and this is that formula's derivative.
-}
areaSlopeByFormula : Int -> Curve -> Float
areaSlopeByFormula direction { a, b, c } =
    let
        cross =
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)

        sign =
            if cross < 0 then
                -1

            else
                1

        slopes =
            [ (b.y - a.y) - (c.y - a.y), (c.x - a.x) - (b.x - a.x), c.y - a.y, a.x - c.x, a.y - b.y, b.x - a.x ]
    in
    sign * nth direction slopes / 3


nth : Int -> List Float -> Float
nth index values =
    Maybe.withDefault 0 (List.head (List.drop index values))



-- VIEW


view : Model -> Html Msg
view model =
    case model.derivative of
        Err why ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        Ok library ->
            Html.div []
                [ Html.div [ HA.class "choices" ]
                    (pressed (model.rasterizer == Exact) (Chose Exact) "roda's exact rasterizer"
                        :: pressed (model.rasterizer == Gezira) (Chose Gezira) "gezira's"
                        :: Html.span [ HA.class "gap" ] []
                        :: List.indexedMap (\i label -> pressed (model.direction == i) (Pointed i) label) directions
                    )
                , case picture library model.rasterizer model.curve of
                    Ok pic ->
                        Html.div [ HA.class "beside" ]
                            [ Html.figure []
                                [ Svg.svg [ SA.class "pixels", SA.viewBox ("0 0 " ++ String.fromFloat Curve.side ++ " " ++ String.fromFloat Curve.side) ]
                                    (List.map (tinted model.direction) (Dict.toList pic)
                                        ++ [ Curve.grid, greyShape, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ]
                                    )
                                ]
                            , Html.div [ HA.class "readings" ] (said model pic)
                            ]

                    Err why ->
                        Html.p [ HA.class "error" ] [ Html.text why ]
                ]


said : Model -> Picture -> List (Html Msg)
said model pic =
    let
        ( _, byPixels ) =
            areaByPixels model.direction pic

        moving =
            Maybe.withDefault "" (List.head (List.drop model.direction directions))
    in
    [ Html.div [ HA.class "reading" ]
        [ Html.span [] [ Html.text ("as " ++ moving ++ " moves a pixel, the area covered changes by") ]
        , Html.output [] [ Html.text (signed byPixels) ]
        , Html.span [] [ Html.text "pixels: every pixel's slope, added up" ]
        ]
    , Html.div [ HA.class "reading" ]
        [ Html.span [] [ Html.text "the curve's own formula says" ]
        , Html.output [] [ Html.text (signed (areaSlopeByFormula model.direction model.curve)) ]
        ]
    , Html.div [ HA.class "reading" ]
        [ Html.span [] [ Html.text "With a slope for every coordinate the curve can go downhill, towards whatever makes its picture more like the grey shape's." ]
        , Html.button [ HA.class "act", HE.onClick Find ]
            [ Html.text
                (case model.finding of
                    Just _ ->
                        "Stop"

                    Nothing ->
                        "Find the grey shape"
                )
            ]
        ]
    ]


signed : Float -> String
signed x =
    if x > 0 then
        "+" ++ decimal 3 x

    else
        decimal 3 x


pressed : Bool -> msg -> String -> Html msg
pressed is msg label =
    Html.button
        [ HA.attribute "aria-pressed"
            (if is then
                "true"

             else
                "false"
            )
        , HE.onClick msg
        ]
        [ Html.text label ]


{-| A pixel tinted by its slope along the chosen direction: one colour
where it would gain cover, the other where it would lose it.
-}
tinted : Int -> ( ( Int, Int ), Pixel ) -> Svg msg
tinted direction ( ( x, y ), p ) =
    let
        s =
            nth direction p.slopes
    in
    Svg.g []
        [ Svg.rect [ SA.class "covered", SA.x (String.fromInt x), SA.y (String.fromInt y), SA.width "1", SA.height "1", SA.fillOpacity (String.fromFloat (0.28 * p.coverage)) ] []
        , Svg.rect
            [ SA.class
                (if s < 0 then
                    "minus"

                 else
                    "plus"
                )
            , SA.x (String.fromInt x)
            , SA.y (String.fromInt y)
            , SA.width "1"
            , SA.height "1"
            , SA.fillOpacity (String.fromFloat (min 1 (4 * abs s)))
            ]
            []
        ]


{-| The grey shape.
-}
greyShape : Svg msg
greyShape =
    Svg.path
        [ SA.class "wanted"
        , SA.d
            ("M"
                ++ String.fromFloat target.a.x
                ++ " "
                ++ String.fromFloat target.a.y
                ++ "Q"
                ++ String.fromFloat target.b.x
                ++ " "
                ++ String.fromFloat target.b.y
                ++ " "
                ++ String.fromFloat target.c.x
                ++ " "
                ++ String.fromFloat target.c.y
                ++ "Z"
            )
        ]
        []



-- DECODE / ENCODE


{-| The shape as the derivative library reads it. A token is its six
numbers and then, for each direction, how each of the six changes along it.
The curve's own numbers each change along one direction, at rate 1. The
line back runs from C to A through the point half way, so that point moves
half as fast as A and as C.
-}
beziers : Curve -> List Token
beziers { a, b, c } =
    let
        unit i =
            List.map
                (\j ->
                    if i == j then
                        1

                    else
                        0
                )
                (List.range 0 5)

        -- along A's x and y, B's (not at all), C's x and y
        lineBack =
            [ [ 0, 0, 0.5, 0, 1, 0 ]
            , [ 0, 0, 0, 0.5, 0, 1 ]
            , [ 0, 0, 0, 0, 0, 0 ]
            , [ 0, 0, 0, 0, 0, 0 ]
            , [ 1, 0, 0.5, 0, 0, 0 ]
            , [ 0, 1, 0, 0.5, 0, 0 ]
            ]
    in
    [ [ a.x, a.y, b.x, b.y, c.x, c.y ] ++ List.concatMap unit (List.range 0 5)
    , [ c.x, c.y, (a.x + c.x) / 2, (a.y + c.y) / 2, a.x, a.y ] ++ List.concat lineBack
    ]


{-| A span from the derivative library: x, y, c, l, and then for each
direction how each of those four changes. Its pixels, each with the
coverage and how the coverage changes.
-}
pixels : Token -> List ( ( Int, Int ), Pixel )
pixels token =
    case token of
        x :: y :: coverage :: length :: changes ->
            if coverage > 0 && length > 0 then
                let
                    slopes =
                        List.map (\k -> nth (4 * k + 2) changes) (List.range 0 (List.length directions - 1))
                in
                List.map (\i -> ( ( floor x + i, floor y ), Pixel coverage slopes )) (List.range 0 (round length - 1))

            else
                []

        _ ->
            []

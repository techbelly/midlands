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
import Figure.Choice as Choice
import Figure.Curve as Curve exposing (Curve, Handle(..))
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
    , direction = { point = B, axis = Across }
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
    , direction : Direction -- the one the picture shows
    , finding : Maybe Descent -- going downhill towards the grey shape, if it is
    }


type Rasterizer
    = Exact -- roda's: a curve cut where it meets the pixel grid, each piece the area under the curve itself
    | Gezira -- gezira's: a cut moved onto the grid when it is near, each piece a straight line


{-| A way the curve can move: one of its points, along one axis.
-}
type alias Direction =
    { point : Handle
    , axis : Axis
    }


type Axis
    = Across
    | Down


{-| A number for each of the six directions, laid out as a curve is:
`slopes.b.y` is the one for B going down. Mostly it is how fast something
changes as the curve moves each way; it can also be how far the curve is to
move each way.
-}
type alias Slopes =
    { a : Point
    , b : Point
    , c : Point
    }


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
    | Pointed Direction
    | Find
    | Stepped


{-| A pixel: how covered it is, and how that changes as the curve moves
each way.
-}
type alias Pixel =
    { coverage : Float
    , slopes : Slopes
    }


type alias Picture =
    Dict ( Int, Int ) Pixel



-- LOGIC


{-| The six directions, in the order the tokens have them: each point in
turn, across and then down.
-}
directions : List Direction
directions =
    [ Direction A Across, Direction A Down, Direction B Across, Direction B Down, Direction C Across, Direction C Down ]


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
                    each negate (slopeOfUnlikeness mine wanted)

                length =
                    sqrt (addedUp (each (\g -> g * g) downhill))
            in
            if stride < 0.004 || length == 0 then
                { model | finding = Nothing }

            else
                { model
                    | curve = moved (each (\g -> stride * g / length) downhill) model.curve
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


slopeOfUnlikeness : Picture -> Picture -> Slopes
slopeOfUnlikeness mine wanted =
    Dict.foldl
        (\at p sums ->
            let
                difference =
                    p.coverage - Maybe.withDefault 0 (Maybe.map .coverage (Dict.get at wanted))
            in
            both (\sum slope -> sum + 2 * difference * slope) sums p.slopes
        )
        flat
        mine


{-| The curve with each coordinate moved so far, and kept in the picture.
-}
moved : Slopes -> Curve -> Curve
moved by curve =
    let
        to =
            both (+) curve by
    in
    { a = within to.a, b = within to.b, c = within to.c }


within : Point -> Point
within p =
    { x = clamp 0 Curve.side p.x, y = clamp 0 Curve.side p.y }


{-| How the area covered changes along a direction, by the pixels: each
pixel's slope, added up.
-}
areaSlopeByPixels : Direction -> Picture -> Float
areaSlopeByPixels direction pic =
    Dict.foldl (\_ p changing -> changing + along direction p.slopes) 0 pic


{-| How the area changes along a direction, by the curve's formula: the
area is a third of |AB × AC|, and this is that formula's derivative.
-}
areaSlopeByFormula : Direction -> Curve -> Float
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
            { a = Point ((b.y - a.y) - (c.y - a.y)) ((c.x - a.x) - (b.x - a.x))
            , b = Point (c.y - a.y) (a.x - c.x)
            , c = Point (a.y - b.y) (b.x - a.x)
            }
    in
    sign * along direction slopes / 3



-- A NUMBER FOR EACH DIRECTION


along : Direction -> Slopes -> Float
along direction slopes =
    let
        atPoint =
            case direction.point of
                A ->
                    slopes.a

                B ->
                    slopes.b

                C ->
                    slopes.c
    in
    case direction.axis of
        Across ->
            atPoint.x

        Down ->
            atPoint.y


{-| One along a direction, and nothing along the others.
-}
oneAlong : Direction -> Slopes
oneAlong direction =
    let
        one =
            case direction.axis of
                Across ->
                    Point 1 0

                Down ->
                    Point 0 1
    in
    case direction.point of
        A ->
            { flat | a = one }

        B ->
            { flat | b = one }

        C ->
            { flat | c = one }


flat : Slopes
flat =
    { a = Point 0 0, b = Point 0 0, c = Point 0 0 }


each : (Float -> Float) -> Slopes -> Slopes
each change slopes =
    let
        point p =
            Point (change p.x) (change p.y)
    in
    { a = point slopes.a, b = point slopes.b, c = point slopes.c }


both : (Float -> Float -> Float) -> Slopes -> Slopes -> Slopes
both join one other =
    let
        point p q =
            Point (join p.x q.x) (join p.y q.y)
    in
    { a = point one.a other.a, b = point one.b other.b, c = point one.c other.c }


addedUp : Slopes -> Float
addedUp slopes =
    slopes.a.x + slopes.a.y + slopes.b.x + slopes.b.y + slopes.c.x + slopes.c.y



-- VIEW


view : Model -> Html Msg
view model =
    case model.derivative of
        Err why ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        Ok library ->
            Html.div []
                [ Html.div [ HA.class "choices" ] (choices model)
                , case picture library model.rasterizer model.curve of
                    Ok pic ->
                        Html.div [ HA.class "beside" ]
                            [ Html.figure [] [ drawn model pic ]
                            , Html.div [ HA.class "readings" ] (said model pic)
                            ]

                    Err why ->
                        Html.p [ HA.class "error" ] [ Html.text why ]
                ]


{-| Each pixel tinted, and over them the grid, the grey shape and the curve.
-}
drawn : Model -> Picture -> Svg Msg
drawn model pic =
    Curve.picture
        (List.map (tinted model.direction) (Dict.toList pic)
            ++ [ Curve.grid, greyShape, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ]
        )


{-| Which rasterizer, and which direction the picture shows.
-}
choices : Model -> List (Html Msg)
choices model =
    [ Choice.button { chosen = model.rasterizer == Exact, choose = Chose Exact } "roda's exact rasterizer"
    , Choice.button { chosen = model.rasterizer == Gezira, choose = Chose Gezira } "gezira's"
    , Html.span [ HA.class "gap" ] []
    ]
        ++ List.map (\direction -> Choice.button { chosen = model.direction == direction, choose = Pointed direction } (label direction)) directions


label : Direction -> String
label direction =
    let
        point =
            case direction.point of
                A ->
                    "A"

                B ->
                    "B"

                C ->
                    "C"

        arrow =
            case direction.axis of
                Across ->
                    "→"

                Down ->
                    "↓"
    in
    point ++ " " ++ arrow


said : Model -> Picture -> List (Html Msg)
said model pic =
    [ Html.div [ HA.class "reading" ]
        [ Html.span [] [ Html.text ("as " ++ label model.direction ++ " moves a pixel, the area covered changes by") ]
        , Html.output [] [ Html.text (signed (areaSlopeByPixels model.direction pic)) ]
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


{-| A pixel tinted by its slope along the chosen direction: one colour
where it would gain cover, the other where it would lose it.
-}
tinted : Direction -> ( ( Int, Int ), Pixel ) -> Svg msg
tinted direction ( place, pixel ) =
    let
        slope =
            along direction pixel.slopes
    in
    Svg.g []
        [ Curve.pixel Curve.Covered place (0.28 * pixel.coverage)
        , Curve.pixel (Curve.bySign slope) place (min 1 (4 * abs slope))
        ]


greyShape : Svg msg
greyShape =
    Curve.shape [ SA.class "wanted" ] target



-- DECODE / ENCODE


{-| The shape as the derivative library reads it. A token is its six
numbers and then, for each direction, how each of the six changes as the
curve moves that way. Every one of the six is a sum of the curve's
coordinates (the line back goes through the point half way from C to A,
which is half of each). So how they change along a direction is what they
would be for a curve that is one along it and nothing along the others.
-}
beziers : Curve -> List Token
beziers curve =
    let
        withChangesAlong direction tokens =
            List.map2 (++) tokens (Curve.beziers (oneAlong direction))
    in
    List.foldl withChangesAlong (Curve.beziers curve) directions


{-| A span from the derivative library: x, y, c, l, and then for each
direction how each of those four changes, which is four numbers laid out as
a span's are. Its pixels, each with the coverage and how the coverage
changes.
-}
pixels : Token -> List ( ( Int, Int ), Pixel )
pixels token =
    case List.filterMap Curve.span (inFours token) of
        [ span, alongAx, alongAy, alongBx, alongBy, alongCx, alongCy ] ->
            let
                pixel =
                    { coverage = span.coverage
                    , slopes =
                        { a = Point alongAx.coverage alongAy.coverage
                        , b = Point alongBx.coverage alongBy.coverage
                        , c = Point alongCx.coverage alongCy.coverage
                        }
                    }
            in
            if Curve.covers span then
                List.map (\i -> ( ( floor span.x + i, floor span.y ), pixel )) (List.range 0 (round span.length - 1))

            else
                []

        _ ->
            []


inFours : List Float -> List (List Float)
inFours numbers =
    case numbers of
        [] ->
            []

        _ ->
            List.take 4 numbers :: inFours (List.drop 4 numbers)

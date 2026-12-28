module Page.Derivative exposing (main)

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


type alias Model =
    { derivative : Result String Ir.Module
    , curve : Curve
    , drag : Drag Handle
    , rasterizer : Rasterizer
    , direction : Direction
    , finding : Maybe Descent
    }


type Rasterizer
    = Exact
    | Gezira


type alias Direction =
    { point : Handle
    , axis : Axis
    }


type Axis
    = Across
    | Down


{-| A number for each of the six directions, laid out as a curve is: `slopes.b.y` is for B going down.
-}
type alias Slopes =
    { a : Point
    , b : Point
    , c : Point
    }


{-| How far the points move at a step, and how unlike the grey shape's picture this one was at the last.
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


type alias Pixel =
    { coverage : Float
    , slopes : Slopes
    }


type alias Picture =
    Dict ( Int, Int ) Pixel


{-| The six directions, in the order the tokens have them: each point in turn, across and then down.
-}
directions : List Direction
directions =
    [ Direction A Across, Direction A Down, Direction B Across, Direction B Down, Direction C Across, Direction C Down ]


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


picture : Ir.Module -> Rasterizer -> Curve -> Result String Picture
picture library rasterizer curve =
    Umgeni.Run.run library (process rasterizer) [] (beziers curve)
        |> Result.map (List.concatMap pixels >> Dict.fromList)


{-| One step downhill, towards the grey shape; the finding stops when a stride is too short to matter.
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
                    map negate (slopeOfUnlikeness mine wanted)

                length =
                    sqrt (sum (map (\g -> g * g) downhill))
            in
            if stride < 0.004 || length == 0 then
                { model | finding = Nothing }

            else
                { model
                    | curve = moved (map (\g -> stride * g / length) downhill) model.curve
                    , finding = Just { stride = stride, unlike = unlike }
                }

        _ ->
            { model | finding = Nothing }


{-| How unlike two pictures are: the differences in coverage, squared and added up.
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
            map2 (\total slope -> total + 2 * difference * slope) sums p.slopes
        )
        zero
        mine


{-| The curve with each coordinate moved so far, and kept in the picture.
-}
moved : Slopes -> Curve -> Curve
moved by curve =
    let
        to =
            map2 (+) curve by
    in
    { a = within to.a, b = within to.b, c = within to.c }


within : Point -> Point
within p =
    { x = clamp 0 Curve.side p.x, y = clamp 0 Curve.side p.y }


areaSlopeByPixels : Direction -> Picture -> Float
areaSlopeByPixels direction pic =
    Dict.foldl (\_ p changing -> changing + along direction p.slopes) 0 pic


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


along : Direction -> Slopes -> Float
along direction slopes =
    let
        atPoint =
            Curve.point direction.point slopes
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
    Curve.put direction.point one zero


zero : Slopes
zero =
    { a = Point 0 0, b = Point 0 0, c = Point 0 0 }


map : (Float -> Float) -> Slopes -> Slopes
map change slopes =
    let
        point p =
            Point (change p.x) (change p.y)
    in
    { a = point slopes.a, b = point slopes.b, c = point slopes.c }


map2 : (Float -> Float -> Float) -> Slopes -> Slopes -> Slopes
map2 join one other =
    let
        point p q =
            Point (join p.x q.x) (join p.y q.y)
    in
    { a = point one.a other.a, b = point one.b other.b, c = point one.c other.c }


sum : Slopes -> Float
sum slopes =
    slopes.a.x + slopes.a.y + slopes.b.x + slopes.b.y + slopes.c.x + slopes.c.y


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


drawn : Model -> Picture -> Svg Msg
drawn model pic =
    Curve.picture
        (List.map (tinted model.direction) (Dict.toList pic)
            ++ [ Curve.grid, greyShape, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ]
        )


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
        arrow =
            case direction.axis of
                Across ->
                    "→"

                Down ->
                    "↓"
    in
    Curve.name direction.point ++ " " ++ arrow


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


{-| The shape as the derivative library reads it: six numbers, then how each changes along each direction.
-}
beziers : Curve -> List Token
beziers curve =
    let
        withChangesAlong direction tokens =
            List.map2 (++) tokens (Curve.beziers (oneAlong direction))
    in
    List.foldl withChangesAlong (Curve.beziers curve) directions


{-| The pixels of a span from the derivative library, each with its coverage and how the coverage changes.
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

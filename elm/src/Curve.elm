module Curve exposing (main)

{-| One curve, filled by gezira's rasterizer.

The Nile is compiled here when the page opens, and run here each time the
curve moves (Umgeni.Run). Each square is a span `Rasterize` gave, as dark as
its coverage. The three control points can be dragged.

The page hands in the Nile and the equations as text (curve.mjs).

-}

import Browser
import Browser.Events
import Html exposing (Html)
import Html.Attributes as HA
import Json.Decode as D
import Nile.Parse
import Svg exposing (Svg)
import Svg.Attributes as SA
import Svg.Events
import Umgeni.Elaborate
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
    { rasterizer = compiled flags
    , source = String.join "\n" (List.drop 1 flags.sources)
    , curve = { a = Point 3.25 18.5, b = Point 10.5 1.5, c = Point 20.75 16.25 }
    , held = Nothing
    }


{-| The mouse is followed only while a point is held, and wherever on the
page it goes.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    case model.held of
        Nothing ->
            Sub.none

        Just _ ->
            Sub.batch
                [ Browser.Events.onMouseMove (D.map Moved mouse)
                , Browser.Events.onMouseUp (D.succeed Released)
                ]



-- TYPES


{-| Nile sources, the types first and then the rasterizer; and the equations
that say what Nile means.
-}
type alias Flags =
    { sources : List String
    , mooi : Umgeni.Elaborate.Sources
    }


type alias Model =
    { rasterizer : Result String Ir.Module -- compiled once
    , source : String -- the rasterizer's Nile, to read beside the picture
    , curve : Curve
    , held : Maybe Grip
    }


{-| A quadratic Bézier, in pixels: it starts at a, ends at c, and is pulled
towards b.
-}
type alias Curve =
    { a : Point
    , b : Point
    , c : Point
    }


type alias Point =
    { x : Float
    , y : Float
    }


type Handle
    = A
    | B
    | C


{-| A point being dragged: which, where it was when it was taken, and where
on the page the mouse was then.
-}
type alias Grip =
    { handle : Handle
    , from : Point
    , mouse : Point
    }


type Msg
    = Held Handle Point -- a point taken, with the mouse at this place on the page
    | Moved Point -- the mouse, now at this place on the page
    | Released


{-| So many pixels of one row, from the one whose centre is (x, y)
rightwards, each covered this much (0 to 1).
-}
type alias Span =
    { x : Float
    , y : Float
    , coverage : Float
    , length : Float
    }



-- LOGIC


{-| The picture is this many pixels each way, and each is drawn this big.
-}
side : Float
side =
    24


zoom : Float
zoom =
    24


compiled : Flags -> Result String Ir.Module
compiled flags =
    Nile.Parse.parseProgram flags.sources
        |> Result.andThen (Umgeni.Elaborate.elaborate flags.mooi)
        |> Result.map .ir


update : Msg -> Model -> Model
update msg model =
    case ( msg, model.held ) of
        ( Held which mouseThen, _ ) ->
            { model | held = Just { handle = which, from = point which model.curve, mouse = mouseThen } }

        ( Moved mouseNow, Just grip ) ->
            { model | curve = put grip.handle (dragged grip mouseNow) model.curve }

        ( Moved _, Nothing ) ->
            model

        ( Released, _ ) ->
            { model | held = Nothing }


{-| Where a held point is now: as far from where it was as the mouse is from
where it was, and no further than the picture's edge.
-}
dragged : Grip -> Point -> Point
dragged grip mouseNow =
    { x = clamp 0 side (grip.from.x + (mouseNow.x - grip.mouse.x) / zoom)
    , y = clamp 0 side (grip.from.y + (mouseNow.y - grip.mouse.y) / zoom)
    }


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


{-| What the rasterizer makes of the curve: the curve and the straight line
back to its start go in, as two Béziers, and spans come out.
-}
rasterized : Ir.Module -> Curve -> Result String (List Span)
rasterized rasterizer { a, b, c } =
    Umgeni.Run.run rasterizer
        "Rasterize"
        []
        [ bezier a b c
        , bezier c { x = (a.x + c.x) / 2, y = (a.y + c.y) / 2 } a
        ]
        |> Result.map (List.filterMap span)


{-| A span that covers nothing is not drawn.
-}
covers : Span -> Bool
covers s =
    s.coverage > 0 && s.length > 0


{-| The area between the curve and the line back, two ways: as the spans
have it, and as the curve's formula does (a third of |AB × AC|).
-}
areaBySpans : List Span -> Float
areaBySpans spans =
    List.sum (List.map (\s -> s.coverage * s.length) (List.filter covers spans))


areaByFormula : Curve -> Float
areaByFormula { a, b, c } =
    abs ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 3



-- VIEW


view : Model -> Html Msg
view model =
    Html.main_ []
        [ Html.figure []
            (case Result.andThen (\rasterizer -> rasterized rasterizer model.curve) model.rasterizer of
                Ok spans ->
                    [ picture model.curve (List.filter covers spans)
                    , Html.figcaption []
                        [ Html.text
                            ("Two Béziers go in and "
                                ++ String.fromInt (List.length spans)
                                ++ " spans come out; the "
                                ++ String.fromInt (List.length (List.filter covers spans))
                                ++ " that cover anything are drawn. They cover "
                                ++ decimal (areaBySpans spans)
                                ++ " pixels. The curve's own formula says "
                                ++ decimal (areaByFormula model.curve)
                                ++ ": gezira moves a cut onto the pixel grid when it falls within a tenth of a pixel of it, and takes each piece as a straight line, so its area is close to the curve's and not equal to it."
                            )
                        ]
                    ]

                Err why ->
                    [ Html.p [ HA.class "error" ] [ Html.text why ] ]
            )
        , Html.pre [] [ Html.text model.source ]
        ]


picture : Curve -> List Span -> Svg Msg
picture curve spans =
    Svg.svg
        [ SA.width (String.fromFloat (side * zoom))
        , SA.height (String.fromFloat (side * zoom))
        , SA.viewBox ("0 0 " ++ String.fromFloat side ++ " " ++ String.fromFloat side)
        ]
        (List.map covered spans
            ++ [ grid
               , controls curve
               , outline curve
               , handle A "A" curve.a
               , handle B "B" curve.b
               , handle C "C" curve.c
               ]
        )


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


{-| The curve as the browser draws it, and the line back.
-}
outline : Curve -> Svg msg
outline { a, b, c } =
    Svg.path [ SA.class "outline", SA.d ("M" ++ at a ++ "Q" ++ at b ++ " " ++ at c ++ "Z") ] []


controls : Curve -> Svg msg
controls { a, b, c } =
    Svg.path [ SA.class "controls", SA.d ("M" ++ at a ++ "L" ++ at b ++ "L" ++ at c) ] []


handle : Handle -> String -> Point -> Svg Msg
handle which name p =
    Svg.g [ SA.class "handle", Svg.Events.on "mousedown" (D.map (Held which) mouse) ]
        [ Svg.circle [ SA.cx (String.fromFloat p.x), SA.cy (String.fromFloat p.y), SA.r "0.4" ] []
        , Svg.text_ [ SA.x (String.fromFloat (p.x + 0.6)), SA.y (String.fromFloat (p.y - 0.5)) ] [ Svg.text name ]
        ]


at : Point -> String
at p =
    String.fromFloat p.x ++ " " ++ String.fromFloat p.y


{-| To two places.
-}
decimal : Float -> String
decimal x =
    let
        hundredths =
            round (x * 100)
    in
    String.fromInt (hundredths // 100) ++ "." ++ String.padLeft 2 '0' (String.fromInt (modBy 100 hundredths))



-- DECODE / ENCODE


{-| Where on the page the mouse is, from any event of the mouse's.
-}
mouse : D.Decoder Point
mouse =
    D.map2 Point (D.field "pageX" D.float) (D.field "pageY" D.float)


{-| A Bézier as the token the rasterizer reads: its three points' six numbers.
-}
bezier : Point -> Point -> Point -> Token
bezier a b c =
    [ a.x, a.y, b.x, b.y, c.x, c.y ]


{-| A CoverageSpan token: x, y, c, l.
-}
span : Token -> Maybe Span
span token =
    case token of
        [ x, y, coverage, length ] ->
            Just (Span x y coverage length)

        _ ->
            Nothing

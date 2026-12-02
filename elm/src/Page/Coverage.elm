module Page.Coverage exposing (main)

{-| One curve, filled by gezira's rasterizer.

The Nile is compiled here when the page opens, and run here each time the
curve moves (Umgeni.Run). Each square is a span `Rasterize` gave, as dark as
its coverage. The three control points can be dragged.

-}

import Browser
import Figure.Drag as Drag exposing (Drag, Point)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Figure.Source
import Html exposing (Html)
import Html.Attributes as HA
import Svg exposing (Svg)
import Svg.Attributes as SA
import Umgeni.Ir as Ir
import Umgeni.Run exposing (Token)



-- ENTRY POINT


main : Program Flags Model Msg
main =
    Browser.element
        { init = \flags -> ( init flags, Cmd.none )
        , update = \msg model -> ( update msg model, Cmd.none )
        , subscriptions = \model -> Sub.map Dragged (Drag.subscriptions model.drag)
        , view = view
        }


init : Flags -> Model
init flags =
    { rasterizer = Figure.Library.elaborated flags
    , source = Figure.Source.between "DecomposeBeziers" "RectangleSpans" (String.join "\n" (List.drop 1 flags.nile))
    , curve = { a = Point 3.25 18.5, b = Point 10.5 1.5, c = Point 20.75 16.25 }
    , drag = Drag.none
    }



-- TYPES


type alias Model =
    { rasterizer : Result String Ir.Module -- compiled once
    , source : String -- the rasterizer's Nile, to read beside the picture
    , curve : Curve
    , drag : Drag Handle
    }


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


type Msg
    = Dragged (Drag.Msg Handle)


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


{-| The picture is this many pixels each way.
-}
side : Float
side =
    24


update : Msg -> Model -> Model
update (Dragged msg) model =
    let
        ( drag, moved ) =
            Drag.update { width = side, at = \which -> point which model.curve } msg model.drag
    in
    { model
        | drag = drag
        , curve =
            case moved of
                Just ( which, to ) ->
                    put which { x = clamp 0 side to.x, y = clamp 0 side to.y } model.curve

                Nothing ->
                    model.curve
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
    Html.div [ HA.class "beside" ]
        [ Html.figure []
            (case Result.andThen (\rasterizer -> rasterized rasterizer model.curve) model.rasterizer of
                Ok spans ->
                    [ picture model.curve (List.filter covers spans)
                    , Html.figcaption []
                        [ Html.text
                            ("Two Béziers go in and "
                                ++ String.fromInt (List.length spans)
                                ++ " spans come out. They cover "
                            )
                        , Html.b [] [ Html.text (decimal 2 (areaBySpans spans)) ]
                        , Html.text " pixels; the curve's own formula says "
                        , Html.b [] [ Html.text (decimal 2 (areaByFormula model.curve)) ]
                        , Html.text "."
                        ]
                    ]

                Err why ->
                    [ Html.p [ HA.class "error" ] [ Html.text why ] ]
            )
        , Figure.Source.view model.source
        ]


picture : Curve -> List Span -> Svg Msg
picture curve spans =
    Svg.svg
        [ SA.class "pixels"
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
    Svg.g (SA.class "handle" :: List.map (HA.map Dragged) (Drag.handle which))
        [ Svg.circle [ SA.cx (String.fromFloat p.x), SA.cy (String.fromFloat p.y), SA.r "0.45" ] []
        , Svg.text_ [ SA.x (String.fromFloat (p.x + 0.7)), SA.y (String.fromFloat (p.y - 0.5)) ] [ Svg.text name ]
        ]


at : Point -> String
at p =
    String.fromFloat p.x ++ " " ++ String.fromFloat p.y



-- DECODE / ENCODE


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

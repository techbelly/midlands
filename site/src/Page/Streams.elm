module Page.Streams exposing (main)

{-| A pipeline, looked into between its stages.

`Rasterize` is four stages joined by arrows. This page runs the first so
many of them over the shape (the pipeline cut short there, and run by
Umgeni.Run) and draws the stream that comes out: Béziers as curves, edge
samples as tinted pixels with a line through them in the order they came,
spans as the picture. Beside it, the stream's first tokens as numbers.

-}

import Browser
import Figure.Curve as Curve exposing (Curve, Handle)
import Figure.Drag as Drag exposing (Drag)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Svg exposing (Svg)
import Svg.Attributes as SA
import Umgeni.Ir as Ir exposing (Process(..))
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
    { library = Figure.Library.elaborated flags
    , curve = Curve.start
    , drag = Drag.none
    , after = 1
    }



-- TYPES


type alias Model =
    { library : Result String Ir.Module -- compiled once
    , curve : Curve
    , drag : Drag Handle
    , after : Int -- the stream shown is the one after this many stages
    }


type Msg
    = Dragged Curve.Msg
    | Looked Int


{-| What a stream between two stages is a stream of.
-}
type Kind
    = Beziers
    | EdgeSamples
    | Spans


{-| A place to look: after so many stages. What the stage before it is
called in the Nile, what flows there, and a sentence about it.
-}
type alias Place =
    { stage : String
    , kind : Kind
    , says : String
    }



-- LOGIC


{-| The pipeline, as gezira writes it:

    Rasterize : Bezier >> CoverageSpan
        ⇒ DecomposeBeziers → SortBy (@x) → SortBy (@y) → CombineEdgeSamples

-}
places : List Place
places =
    [ Place "Bezier" Beziers "What goes in: two Béziers, the curve and the line back. Six numbers each."
    , Place "DecomposeBeziers" EdgeSamples "Each curve cut in half, and in half again, until every piece lies inside one pixel. A piece says where it is, how much of its pixel lies to its right (a), and how tall it is (h). They come out in the order they lie along the curve, and then along the line back: follow the thin line."
    , Place "SortBy (@x)" EdgeSamples "The same samples, in order of x: column by column."
    , Place "SortBy (@y)" EdgeSamples "And now by y. The sort keeps what was in order already, so this is row by row, and left to right along each row."
    , Place "CombineEdgeSamples" Spans "One pass along each row, adding up. Out come spans: a pixel, how covered it is (c), and how many pixels in a row are covered the same (l)."
    ]


update : Msg -> Model -> Model
update msg model =
    case msg of
        Dragged dragged ->
            let
                ( curve, drag ) =
                    Curve.update dragged ( model.curve, model.drag )
            in
            { model | curve = curve, drag = drag }

        Looked after ->
            { model | after = after }


{-| The stream after the first so many stages of `Rasterize`: the library
with one more pipeline in it, `Rasterize` cut short, run over the shape.
-}
streamAfter : Int -> Curve -> Ir.Module -> Result String (List Token)
streamAfter count curve library =
    case List.filterMap rasterize library.processes of
        pipeline :: _ ->
            Umgeni.Run.run
                { library | processes = PipelineProcess { pipeline | name = "CutShort", stages = List.take count pipeline.stages } :: library.processes }
                "CutShort"
                []
                (Curve.beziers curve)

        [] ->
            Err "This library has no pipeline called Rasterize."


rasterize : Process -> Maybe Ir.Pipeline
rasterize process =
    case process of
        PipelineProcess p ->
            if p.name == "Rasterize" then
                Just p

            else
                Nothing

        _ ->
            Nothing



-- VIEW


view : Model -> Html Msg
view model =
    let
        place =
            List.head (List.drop model.after places) |> Maybe.withDefault (Place "" Beziers "")
    in
    Html.div []
        [ Html.div [ HA.class "pipeline" ] (List.indexedMap (stageButton model.after) places |> List.intersperse (Html.span [ HA.class "arrow" ] [ Html.text "→" ]))
        , case Result.andThen (streamAfter model.after model.curve) model.library of
            Ok stream ->
                Html.div [ HA.class "beside" ]
                    [ Html.figure []
                        [ Svg.svg [ SA.class "pixels", SA.viewBox ("0 0 " ++ String.fromFloat Curve.side ++ " " ++ String.fromFloat Curve.side) ]
                            (drawn place.kind stream ++ [ Curve.grid, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ])
                        , Html.figcaption [] [ Html.text place.says ]
                        ]
                    , tokens place.kind stream
                    ]

            Err why ->
                Html.p [ HA.class "error" ] [ Html.text why ]
        ]


stageButton : Int -> Int -> Place -> Html Msg
stageButton looking index place =
    Html.button
        [ HA.attribute "aria-pressed"
            (if index == looking then
                "true"

             else
                "false"
            )
        , HE.onClick (Looked index)
        ]
        [ Html.text place.stage ]


{-| A stream as a picture.
-}
drawn : Kind -> List Token -> List (Svg msg)
drawn kind stream =
    case kind of
        Beziers ->
            []

        EdgeSamples ->
            List.filterMap sample stream ++ [ order stream ]

        Spans ->
            List.map Curve.covered (List.filter Curve.covers (List.filterMap Curve.span stream))


{-| An edge sample: its pixel, tinted by the area it says (one colour for
an edge going down, another for one going up).
-}
sample : Token -> Maybe (Svg msg)
sample token =
    case token of
        [ x, y, a, _ ] ->
            Just
                (Svg.rect
                    [ SA.class
                        (if a < 0 then
                            "minus"

                         else
                            "plus"
                        )
                    , SA.x (String.fromFloat (x - 0.5))
                    , SA.y (String.fromFloat (y - 0.5))
                    , SA.width "1"
                    , SA.height "1"
                    , SA.fillOpacity (String.fromFloat (0.15 + 0.85 * min 1 (abs a)))
                    ]
                    []
                )

        _ ->
            Nothing


{-| A line through the samples in the order they came.
-}
order : List Token -> Svg msg
order stream =
    let
        centre token =
            case token of
                x :: y :: _ ->
                    String.fromFloat x ++ " " ++ String.fromFloat y

                _ ->
                    ""
    in
    Svg.polyline [ SA.class "order", SA.points (String.join " " (List.map centre stream)) ] []


{-| A stream as numbers: its first tokens, a row each.
-}
tokens : Kind -> List Token -> Html msg
tokens kind stream =
    let
        shown =
            14

        fields =
            case kind of
                Beziers ->
                    [ "A.x", "A.y", "B.x", "B.y", "C.x", "C.y" ]

                EdgeSamples ->
                    [ "x", "y", "a", "h" ]

                Spans ->
                    [ "x", "y", "c", "l" ]
    in
    Html.div [ HA.class "stream" ]
        [ Html.table []
            (Html.tr [] (List.map (\name -> Html.th [] [ Html.text name ]) fields)
                :: List.map (\token -> Html.tr [] (List.map (\n -> Html.td [] [ Html.text (decimal 2 n) ]) token)) (List.take shown stream)
            )
        , Html.p []
            [ Html.text
                (String.fromInt (List.length stream)
                    ++ " tokens"
                    ++ (if List.length stream > shown then
                            "; the first " ++ String.fromInt shown ++ " are shown."

                        else
                            "."
                       )
                )
            ]
        ]

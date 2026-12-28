module Page.Streams exposing (main)

import Browser
import Figure.Choice as Choice
import Figure.Curve as Curve exposing (Curve, Handle)
import Figure.Drag as Drag exposing (Drag)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Html exposing (Html)
import Html.Attributes as HA
import Svg exposing (Svg)
import Svg.Attributes as SA
import Umgeni.Ir as Ir exposing (Process(..))
import Umgeni.Run exposing (Token)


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


type alias Model =
    { library : Result String Ir.Module
    , curve : Curve
    , drag : Drag Handle
    , after : Int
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


{-| A place to look: the stage before it as the Nile names it, what flows there, and a sentence about it.
-}
type alias Place =
    { stage : String
    , kind : Kind
    , says : String
    }


{-| The places to look along Rasterize, in order: before its first stage, then after each.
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


streamAfter : Int -> Curve -> Ir.Module -> Result String (List Token)
streamAfter count curve library =
    case Figure.Library.process "Rasterize" library of
        Just (PipelineProcess pipeline) ->
            Umgeni.Run.run
                { library | processes = PipelineProcess { pipeline | name = "CutShort", stages = List.take count pipeline.stages } :: library.processes }
                "CutShort"
                []
                (Curve.beziers curve)

        _ ->
            Err "This library has no pipeline called Rasterize."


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
                        [ Curve.picture (drawn place.kind stream ++ [ Curve.grid, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ])
                        , Html.figcaption [] [ Html.text place.says ]
                        ]
                    , tokens place.kind stream
                    ]

            Err why ->
                Html.p [ HA.class "error" ] [ Html.text why ]
        ]


stageButton : Int -> Int -> Place -> Html Msg
stageButton looking index place =
    Choice.button { chosen = index == looking, choose = Looked index } place.stage


drawn : Kind -> List Token -> List (Svg msg)
drawn kind stream =
    case kind of
        Beziers ->
            []

        EdgeSamples ->
            List.filterMap sample stream ++ [ order stream ]

        Spans ->
            List.map Curve.covered (List.filter Curve.covers (List.filterMap Curve.span stream))


{-| An edge sample as the pixel its point is in, tinted by the area it says.
-}
sample : Token -> Maybe (Svg msg)
sample token =
    case token of
        [ x, y, area, _ ] ->
            Just (Curve.pixel (Curve.bySign area) ( floor x, floor y ) (0.15 + 0.85 * min 1 (abs area)))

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


tokens : Kind -> List Token -> Html msg
tokens kind stream =
    Html.div [ HA.class "stream" ]
        [ Html.table [] (heading (fields kind) :: List.map row (List.take shown stream))
        , Html.p [] [ Html.text (howMany stream) ]
        ]


{-| How many of a stream's tokens are shown as numbers.
-}
shown : Int
shown =
    14


fields : Kind -> List String
fields kind =
    case kind of
        Beziers ->
            [ "A.x", "A.y", "B.x", "B.y", "C.x", "C.y" ]

        EdgeSamples ->
            [ "x", "y", "a", "h" ]

        Spans ->
            [ "x", "y", "c", "l" ]


heading : List String -> Html msg
heading names =
    Html.tr [] (List.map (\name -> Html.th [] [ Html.text name ]) names)


row : Token -> Html msg
row token =
    Html.tr [] (List.map (\number -> Html.td [] [ Html.text (decimal 2 number) ]) token)


howMany : List Token -> String
howMany stream =
    String.fromInt (List.length stream)
        ++ " tokens"
        ++ (if List.length stream > shown then
                "; the first " ++ String.fromInt shown ++ " are shown."

            else
                "."
           )

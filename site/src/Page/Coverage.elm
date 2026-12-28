module Page.Coverage exposing (main)

import Browser
import Figure.Curve as Curve exposing (Curve, Handle, Span)
import Figure.Drag as Drag exposing (Drag)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Figure.Source
import Html exposing (Html)
import Html.Attributes as HA
import Umgeni.Ir as Ir
import Umgeni.Run


main : Program Flags Model Msg
main =
    Browser.element
        { init = \flags -> ( init flags, Cmd.none )
        , update = \msg model -> ( update msg model, Cmd.none )
        , subscriptions = \model -> Drag.subscriptions model.drag
        , view = view
        }


init : Flags -> Model
init flags =
    { rasterizer = Figure.Library.elaborated flags
    , source = Figure.Source.between "DecomposeBeziers" "RectangleSpans" (String.join "\n" (List.drop 1 flags.nile))
    , curve = Curve.start
    , drag = Drag.none
    }


type alias Model =
    { rasterizer : Result String Ir.Module
    , source : String
    , curve : Curve
    , drag : Drag Handle
    }


type alias Msg =
    Curve.Msg


update : Msg -> Model -> Model
update msg model =
    let
        ( curve, drag ) =
            Curve.update msg ( model.curve, model.drag )
    in
    { model | curve = curve, drag = drag }


rasterized : Ir.Module -> Curve -> Result String (List Span)
rasterized rasterizer curve =
    Umgeni.Run.run rasterizer "Rasterize" [] (Curve.beziers curve)
        |> Result.map (List.filterMap Curve.span)


areaOf : List Span -> Float
areaOf spans =
    List.sum (List.map (\s -> s.coverage * s.length) (List.filter Curve.covers spans))


view : Model -> Html Msg
view model =
    Html.div [ HA.class "beside" ]
        [ Html.figure []
            (case Result.andThen (\rasterizer -> rasterized rasterizer model.curve) model.rasterizer of
                Ok spans ->
                    [ Curve.picture
                        (List.map Curve.covered (List.filter Curve.covers spans)
                            ++ [ Curve.grid, Curve.outline model.curve, Curve.handles model.curve ]
                        )
                    , Html.figcaption []
                        [ Html.text ("Two Béziers go in and " ++ String.fromInt (List.length spans) ++ " spans come out. They cover ")
                        , Html.b [] [ Html.text (decimal 2 (areaOf spans)) ]
                        , Html.text " pixels; the curve's own formula says "
                        , Html.b [] [ Html.text (decimal 2 (Curve.area model.curve)) ]
                        , Html.text "."
                        ]
                    ]

                Err why ->
                    [ Html.p [ HA.class "error" ] [ Html.text why ] ]
            )
        , Figure.Source.view model.source
        ]

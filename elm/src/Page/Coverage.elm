module Page.Coverage exposing (main)

{-| One curve, filled by gezira's rasterizer.

The Nile is compiled here when the page opens, and run here each time the
curve moves (Umgeni.Run). Each square is a span `Rasterize` gave, as dark as
its coverage. The three control points can be dragged.

-}

import Browser
import Figure.Curve as Curve exposing (Curve, Handle, Span)
import Figure.Drag as Drag exposing (Drag)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Figure.Source
import Html exposing (Html)
import Html.Attributes as HA
import Svg
import Svg.Attributes as SA
import Umgeni.Ir as Ir
import Umgeni.Run



-- ENTRY POINT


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



-- TYPES


type alias Model =
    { rasterizer : Result String Ir.Module -- compiled once
    , source : String -- the rasterizer's Nile, to read beside the picture
    , curve : Curve
    , drag : Drag Handle
    }


type alias Msg =
    Curve.Msg



-- LOGIC


update : Msg -> Model -> Model
update msg model =
    let
        ( curve, drag ) =
            Curve.update msg ( model.curve, model.drag )
    in
    { model | curve = curve, drag = drag }


{-| What the rasterizer makes of the shape: Béziers go in and spans come
out.
-}
rasterized : Ir.Module -> Curve -> Result String (List Span)
rasterized rasterizer curve =
    Umgeni.Run.run rasterizer "Rasterize" [] (Curve.beziers curve)
        |> Result.map (List.filterMap Curve.span)


{-| The area the spans cover.
-}
areaOf : List Span -> Float
areaOf spans =
    List.sum (List.map (\s -> s.coverage * s.length) (List.filter Curve.covers spans))



-- VIEW


view : Model -> Html Msg
view model =
    Html.div [ HA.class "beside" ]
        [ Html.figure []
            (case Result.andThen (\rasterizer -> rasterized rasterizer model.curve) model.rasterizer of
                Ok spans ->
                    [ Svg.svg [ SA.class "pixels", SA.viewBox ("0 0 " ++ String.fromFloat Curve.side ++ " " ++ String.fromFloat Curve.side) ]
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

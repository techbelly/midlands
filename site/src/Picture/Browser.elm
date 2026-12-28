module Picture.Browser exposing (drawing, easierToPointAt)

import Html
import Html.Attributes as HA
import Picture.Xml as Xml
import Svg exposing (Svg)


{-| An element of the file as SVG for the browser, with whatever else is wanted on it.
-}
drawing : List (Html.Attribute msg) -> Xml.Node -> Svg msg
drawing also node =
    case node of
        Xml.Element name attributes inside ->
            Svg.node name
                (List.map (\( attribute, value ) -> HA.attribute attribute value) attributes ++ also)
                (List.map (drawing []) inside)

        Xml.Text text ->
            Svg.text text


{-| A shape with its line no thinner than nine of the drawing's units.
-}
easierToPointAt : Xml.Node -> Xml.Node
easierToPointAt node =
    let
        thickened ( attribute, value ) =
            if attribute == "stroke-width" then
                ( attribute, String.fromFloat (max 9 (String.toFloat value |> Maybe.withDefault 1)) )

            else
                ( attribute, value )
    in
    case node of
        Xml.Element name attributes inside ->
            Xml.Element name (List.map thickened attributes) inside

        Xml.Text _ ->
            node

module Picture.Stream exposing (view)

{-| A stream's tokens drawn over the picture as what they are: cubics and
Béziers as curves, edge samples as a dot in each one's pixel, spans as the
stretches of row they cover. Pixels are not drawn: the layer is them.
-}

import Picture.Painting exposing (Extent, Token, Tokens(..))
import Svg exposing (Svg)
import Svg.Attributes as SA


{-| The tokens, on a sheet the size of the picture. `perUnit` is how many
pixels one of the tokens' own units is: a stream that has not been through
the view yet is still in the drawing's units.
-}
view : Extent -> { tokens : Tokens, perUnit : Float } -> List Token -> Svg msg
view extent stream tokens =
    let
        drawn class shape =
            [ Svg.path [ SA.class class, SA.d (String.join " " (List.map shape tokens)) ] [] ]
    in
    Svg.svg
        [ SA.viewBox ("0 0 " ++ String.fromInt extent.width ++ " " ++ String.fromInt extent.height)
        , SA.class "picture-stream"
        ]
        (case stream.tokens of
            Cubics ->
                drawn "curves" (cubic stream.perUnit)

            Beziers ->
                drawn "curves" (bezier stream.perUnit)

            EdgeSamples ->
                drawn "samples" sample

            Spans ->
                drawn "spans" span

            PathCommands ->
                []

            Pixels ->
                []
        )


cubic : Float -> Token -> String
cubic perUnit token =
    case List.map (\number -> String.fromFloat (perUnit * number)) token of
        [ ax, ay, bx, by, cx, cy, dx, dy ] ->
            String.join " " [ "M", ax, ay, "C", bx, by, cx, cy, dx, dy ]

        _ ->
            ""


bezier : Float -> Token -> String
bezier perUnit token =
    case List.map (\number -> String.fromFloat (perUnit * number)) token of
        [ ax, ay, bx, by, cx, cy ] ->
            String.join " " [ "M", ax, ay, "Q", bx, by, cx, cy ]

        _ ->
            ""


{-| An edge sample is at a pixel: a dot in it.
-}
sample : Token -> String
sample token =
    case token of
        x :: y :: _ ->
            String.join " " [ "M", String.fromFloat (toFloat (floor x) + 0.2), String.fromFloat (toFloat (floor y) + 0.2), "h 0.6 v 0.6 h -0.6 z" ]

        _ ->
            ""


{-| A span is so many pixels of a row from where it starts. One that
covers nothing, or is no pixels long, paints nothing and is not drawn.
-}
span : Token -> String
span token =
    case token of
        [ x, y, coverage, length ] ->
            if coverage > 0 && length > 0 then
                String.join " " [ "M", String.fromFloat (toFloat (floor x)), String.fromFloat (toFloat (floor y) + 0.5), "h", String.fromFloat length ]

            else
                ""

        _ ->
            ""

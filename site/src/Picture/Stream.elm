module Picture.Stream exposing (view)

import Picture.Painting exposing (Extent, Token, Tokens(..))
import Svg exposing (Svg)
import Svg.Attributes as SA


{-| The tokens drawn on a sheet the size of the picture; `perUnit` is pixels to one of their own units.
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


sample : Token -> String
sample token =
    case token of
        x :: y :: _ ->
            String.join " " [ "M", String.fromFloat (toFloat (floor x) + 0.2), String.fromFloat (toFloat (floor y) + 0.2), "h 0.6 v 0.6 h -0.6 z" ]

        _ ->
            ""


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

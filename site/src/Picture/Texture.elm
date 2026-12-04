module Picture.Texture exposing (color, inNile, named, painting, real, written)

{-| A file's gradients, written in Nile.

gezira has gradients, but a gradient of a picture's own has no process to
be run by until someone writes one. This writes a texture for each, in
Nile's text, for the page to compile with gezira.

-}

import Dict
import Picture.Scene exposing (Color, Gradient, Point, Reach(..), Scene)


{-| A texture for each of the file's gradients, and under each the
pipeline that paints spans with it.
-}
inNile : Scene -> String
inNile scene =
    Dict.toList scene.gradients
        |> List.map (\( name, gradient ) -> written name gradient ++ "\n\n" ++ paintingInNile name)
        |> String.join "\n\n"


{-| A gradient as gezira has them: how far along a pixel is, from 0 to 1,
and then the colour at that far along, each stretch between two stops a
ColorSpan. The pixel is taken back to the drawing's units first (⁻¹ V),
since that is where the file says the gradient lies.
-}
written : String -> Gradient -> String
written name gradient =
    let
        along =
            case gradient.reach of
                Along from to ->
                    "LinearGradient (" ++ point from ++ ", " ++ point to ++ ")"

                Around centre radius ->
                    "RadialGradient (" ++ point centre ++ ", " ++ real radius ++ ")"
    in
    String.join "\n"
        [ named name ++ " (V : Matrix) : Texture"
        , "    ⇒ TransformPoints (⁻¹ V) → " ++ along ++ " → PadGradient →"
        , "      ApplyColorSpans (" ++ String.join " →\n                       " (stretches gradient.stops) ++ ")"
        ]


paintingInNile : String -> String
paintingInNile name =
    String.join "\n"
        [ painting name ++ " (V : Matrix) : CoverageSpan >> (Color, CoveragePoint)"
        , "    ⇒ ApplyTexture (" ++ named name ++ " (V))"
        ]


{-| A ColorSpan for each two stops next to each other, as long as they are
apart. A ColorSpan goes on past its end at the same slope, so the stops
are made to run the whole way: from 0, in the first stop's colour, and to
1, in the last's.
-}
stretches : List ( Float, Color ) -> List String
stretches stops =
    let
        before =
            List.take 1 stops |> List.filter (\( at, _ ) -> at > 0) |> List.map (\( _, its ) -> ( 0, its ))

        after =
            List.take 1 (List.reverse stops) |> List.filter (\( at, _ ) -> at < 1) |> List.map (\( _, its ) -> ( 1, its ))

        wholeWay =
            case before ++ stops ++ after of
                [ only ] ->
                    [ only, only ]

                several ->
                    several

        stretch ( from, start ) ( to, end ) =
            "ColorSpan (" ++ color start ++ ", " ++ color end ++ ", " ++ real (max 0.001 (to - from)) ++ ")"
    in
    List.map2 stretch wholeWay (List.drop 1 wholeWay)


{-| The Nile name of the texture for the gradient a file calls by this
name, and of the pipeline that paints with it. A Nile process's name is
letters and digits and starts with a capital.
-}
named : String -> String
named name =
    let
        kept =
            String.filter Char.isAlphaNum name
    in
    String.toUpper (String.left 1 kept) ++ String.dropLeft 1 kept ++ "Paint"


painting : String -> String
painting name =
    named name ++ "ed"


color : Color -> String
color its =
    "(" ++ String.join ", " (List.map real [ its.alpha, its.red, its.green, its.blue ]) ++ ")"


point : Point -> String
point its =
    "(" ++ real its.x ++ ", " ++ real its.y ++ ")"


{-| A number as Nile reads one, to three places.
-}
real : Float -> String
real value =
    String.fromFloat (toFloat (round (value * 1000)) / 1000)

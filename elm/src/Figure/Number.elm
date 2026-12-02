module Figure.Number exposing (decimal)

{-| Numbers as a page shows them.
-}


{-| To so many places.
-}
decimal : Int -> Float -> String
decimal places x =
    let
        scale =
            10 ^ places

        scaled =
            round (abs x * toFloat scale)

        sign =
            if x < 0 && scaled /= 0 then
                "−"

            else
                ""
    in
    if places <= 0 then
        sign ++ String.fromInt scaled

    else
        sign ++ String.fromInt (scaled // scale) ++ "." ++ String.padLeft places '0' (String.fromInt (modBy scale scaled))

module Figure.Number exposing (decimal, grouped)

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


{-| A whole number with its thousands marked off.
-}
grouped : Int -> String
grouped number =
    let
        digits =
            String.fromInt number
    in
    if String.length digits <= 3 then
        digits

    else
        grouped (number // 1000) ++ "," ++ String.padLeft 3 '0' (String.fromInt (modBy 1000 number))

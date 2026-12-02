module Figure.Source exposing (between, view)

{-| Source text, set to be read: Nile or Mooi beside the picture it draws.
A line that is a comment is marked as one, and so is a line that starts a
definition (it starts at the margin), which is all the colouring there is.
-}

import Html exposing (Html)
import Html.Attributes as HA


view : String -> Html msg
view source =
    Html.pre [ HA.class "source" ]
        (String.lines (String.trimRight source)
            |> List.map line
            |> List.intersperse (Html.text "\n")
        )


line : String -> Html msg
line text =
    if String.startsWith "--" (String.trimLeft text) then
        Html.span [ HA.class "comment" ] [ Html.text text ]

    else if text /= "" && not (String.startsWith " " text) then
        Html.span [ HA.class "head" ] [ Html.text text ]

    else
        Html.text text


{-| The part of a source from the line that starts with one text up to the
line that starts with another (or to the end, if none does).
-}
between : String -> String -> String -> String
between from to source =
    String.lines source
        |> dropUntil (String.startsWith from)
        |> takeUntil (String.startsWith to)
        |> String.join "\n"


dropUntil : (a -> Bool) -> List a -> List a
dropUntil found items =
    case items of
        [] ->
            []

        first :: rest ->
            if found first then
                items

            else
                dropUntil found rest


takeUntil : (a -> Bool) -> List a -> List a
takeUntil found items =
    case items of
        [] ->
            []

        first :: rest ->
            if found first then
                []

            else
                first :: takeUntil found rest

module Figure.Source exposing (between, definition, plain, view)

{-| Source text, set to be read: Nile or mooi beside the picture it draws.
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


{-| Text that is not Nile or mooi (generated code, bytes): as it is.
-}
plain : String -> Html msg
plain source =
    Html.pre [ HA.class "source" ] [ Html.text source ]


line : String -> Html msg
line text =
    if String.startsWith "--" (String.trimLeft text) then
        Html.span [ HA.class "comment" ] [ Html.text text ]

    else if text /= "" && not (String.startsWith " " text) then
        Html.span [ HA.class "head" ] [ Html.text text ]

    else
        Html.text text


{-| The part of a source from the line that starts with one text up to
the next line after it that starts with another (or to the end, if none
does).
-}
between : String -> String -> String -> String
between from to source =
    case dropUntil (String.startsWith from) (String.lines source) of
        first :: rest ->
            String.join "\n" (first :: takeUntil (String.startsWith to) rest)

        [] ->
            ""


{-| What a Nile source says of a name: the line that starts with it, the
indented lines under that, and the comment just above. Nothing, if the
source does not define the name.
-}
definition : String -> String -> Maybe String
definition name source =
    let
        starts text =
            String.startsWith (name ++ " ") text

        isComment text =
            String.startsWith "--" text

        belongs text =
            text == "" || String.startsWith " " text

        ( before, from ) =
            splitWhere starts (String.lines source)

        commentAbove =
            List.reverse (takeWhile isComment (List.reverse before))
    in
    case from of
        first :: rest ->
            Just (String.trimRight (String.join "\n" (commentAbove ++ first :: takeWhile belongs rest)))

        [] ->
            Nothing


{-| The items before the first that is found, and those from it on.
-}
splitWhere : (a -> Bool) -> List a -> ( List a, List a )
splitWhere found items =
    case items of
        [] ->
            ( [], [] )

        first :: rest ->
            if found first then
                ( [], items )

            else
                Tuple.mapFirst ((::) first) (splitWhere found rest)


takeWhile : (a -> Bool) -> List a -> List a
takeWhile keep items =
    takeUntil (not << keep) items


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

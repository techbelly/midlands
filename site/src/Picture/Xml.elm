module Picture.Xml exposing (Node(..), attribute, elements, read, words)

{-| An XML file read into its elements: as much of XML as a drawing saved
as SVG uses. Comments, the `<?xml … ?>` line and a doctype are passed over;
there are no namespaces and no CDATA.
-}


type Node
    = Element String (List ( String, String )) (List Node) -- its name, its attributes, what is inside it
    | Text String


{-| The file's one outermost element.
-}
read : String -> Result String Node
read source =
    case nodes source of
        Ok ( [ (Element _ _ _) as root ], _ ) ->
            Ok root

        Ok _ ->
            Err "the file is not one element with the rest inside it"

        Err why ->
            Err why


attribute : String -> Node -> Maybe String
attribute name node =
    case node of
        Element _ attributes _ ->
            List.filter (\( key, _ ) -> key == name) attributes
                |> List.head
                |> Maybe.map Tuple.second

        Text _ ->
            Nothing


{-| The elements directly inside one, each with its name.
-}
elements : Node -> List ( String, Node )
elements node =
    case node of
        Element _ _ inside ->
            List.filterMap named inside

        Text _ ->
            []


named : Node -> Maybe ( String, Node )
named node =
    case node of
        Element name _ _ ->
            Just ( name, node )

        Text _ ->
            Nothing


{-| The text directly inside an element.
-}
words : Node -> String
words node =
    case node of
        Element _ _ inside ->
            String.concat (List.map ownText inside)

        Text text ->
            text


ownText : Node -> String
ownText node =
    case node of
        Text text ->
            text

        Element _ _ _ ->
            ""



-- READING


{-| The nodes from here to the tag that closes the element they are in (or
to the end of the file), and what comes after that tag.
-}
nodes : String -> Result String ( List Node, String )
nodes source =
    case splitAt "<" source of
        Nothing ->
            Ok ( textBefore source [], "" )

        Just ( before, after ) ->
            if String.startsWith "!--" after then
                skipPast "-->" before after

            else if String.startsWith "?" after then
                skipPast "?>" before after

            else if String.startsWith "!" after then
                skipPast ">" before after

            else if String.startsWith "/" after then
                Ok ( textBefore before [], splitAt ">" after |> Maybe.map Tuple.second |> Maybe.withDefault "" )

            else
                element after |> Result.map (Tuple.mapFirst (textBefore before))


skipPast : String -> String -> String -> Result String ( List Node, String )
skipPast mark before after =
    case splitAt mark after of
        Just ( _, rest ) ->
            nodes rest |> Result.map (Tuple.mapFirst (textBefore before))

        Nothing ->
            Err ("something that opens with <" ++ String.left 3 after ++ " is not closed")


{-| An element whose tag has just been opened, and the nodes that follow it.
-}
element : String -> Result String ( List Node, String )
element afterOpening =
    case splitAt ">" afterOpening of
        Nothing ->
            Err ("a tag is not closed: <" ++ String.left 20 afterOpening)

        Just ( tag, rest ) ->
            let
                alone =
                    String.endsWith "/" tag

                written =
                    String.trim
                        (if alone then
                            String.dropRight 1 tag

                         else
                            tag
                        )

                name =
                    String.words written |> List.head |> Maybe.withDefault ""

                attributes =
                    attributesIn (String.dropLeft (String.length name) written)
            in
            if alone then
                nodes rest |> Result.map (Tuple.mapFirst ((::) (Element name attributes [])))

            else
                nodes rest
                    |> Result.andThen
                        (\( inside, afterClosing ) ->
                            nodes afterClosing |> Result.map (Tuple.mapFirst ((::) (Element name attributes inside)))
                        )


{-| Text between tags is a node unless it is only space.
-}
textBefore : String -> List Node -> List Node
textBefore text following =
    if String.trim text == "" then
        following

    else
        Text (plain text) :: following


{-| A tag's attributes: `name="value"` or `name='value'`, one after another.
-}
attributesIn : String -> List ( String, String )
attributesIn written =
    case splitAt "=" written of
        Nothing ->
            []

        Just ( name, afterEquals ) ->
            let
                opened =
                    String.trimLeft afterEquals

                quote =
                    String.left 1 opened
            in
            case splitAt quote (String.dropLeft 1 opened) of
                Just ( value, rest ) ->
                    ( String.trim name, plain value ) :: attributesIn rest

                Nothing ->
                    []


{-| Text as it reads, with XML's five escapes undone.
-}
plain : String -> String
plain text =
    text
        |> String.replace "&lt;" "<"
        |> String.replace "&gt;" ">"
        |> String.replace "&quot;" "\""
        |> String.replace "&apos;" "'"
        |> String.replace "&amp;" "&"


{-| What is before the first of a mark, and what is after it.
-}
splitAt : String -> String -> Maybe ( String, String )
splitAt mark source =
    case String.indexes mark source of
        first :: _ ->
            Just ( String.left first source, String.dropLeft (first + String.length mark) source )

        [] ->
            Nothing

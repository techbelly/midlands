module Nile.Preprocess exposing (dedent, eol, indent, lineNumbers, preprocess)

{-| Nile's layout made plain for the grammar: physical lines are joined into
logical ones (inside brackets, or after a line that ends with →), `--`
comments go, and indentation becomes three marks: the end of a logical line,
an indent and a dedent.
-}


eol : Char
eol =
    '\u{0001}'


indent : Char
indent =
    '\u{0002}'


dedent : Char
dedent =
    '\u{0003}'


type alias Logical =
    { indent : Int
    , text : String
    , line : Int
    }


type alias Joining =
    { current : Maybe Logical
    , depth : Int
    , done : List Logical
    }


whitespace : Char -> Bool
whitespace c =
    c == ' ' || c == '\t' || c == '\u{000D}' || c == '\u{000C}' || c == '\u{000B}' || c == '\u{00A0}'


trimRight : String -> String
trimRight s =
    String.fromList (List.reverse (dropWhile whitespace (List.reverse (String.toList s))))


dropWhile : (a -> Bool) -> List a -> List a
dropWhile drop list =
    case list of
        x :: rest ->
            if drop x then
                dropWhile drop rest

            else
                list

        [] ->
            []


uncommented : String -> String
uncommented line =
    case String.indexes "--" line of
        at :: _ ->
            String.left at line

        [] ->
            line


logicalLines : String -> Result String (List Logical)
logicalLines source =
    let
        step ( number, physical ) so =
            so
                |> Result.andThen
                    (\joining ->
                        let
                            raw =
                                trimRight (uncommented physical)

                            text =
                                String.fromList (dropWhile whitespace (String.toList raw))
                        in
                        if raw == "" && joining.current == Nothing then
                            Ok joining

                        else if String.any (\c -> Char.toCode c <= 3) raw then
                            Err ("line " ++ String.fromInt number ++ ": source contains reserved control characters")

                        else
                            let
                                current =
                                    case joining.current of
                                        Nothing ->
                                            { indent = String.length raw - String.length text, text = text, line = number }

                                        Just c ->
                                            { c | text = c.text ++ " " ++ text }

                                depth =
                                    String.foldl
                                        (\ch d ->
                                            if ch == '(' || ch == '[' || ch == '{' then
                                                d + 1

                                            else if ch == ')' || ch == ']' || ch == '}' then
                                                d - 1

                                            else
                                                d
                                        )
                                        joining.depth
                                        text
                            in
                            if depth < 0 then
                                Err ("line " ++ String.fromInt number ++ ": unbalanced brackets")

                            else if depth > 0 || String.endsWith "→" current.text then
                                Ok { joining | current = Just current, depth = depth }

                            else if current.text /= "" then
                                Ok { current = Nothing, depth = depth, done = current :: joining.done }

                            else
                                Ok { joining | current = Nothing, depth = depth }
                    )
    in
    List.foldl step (Ok { current = Nothing, depth = 0, done = [] }) (List.indexedMap (\i l -> ( i + 1, l )) (String.split "\n" source))
        |> Result.andThen
            (\joining ->
                case joining.current of
                    Nothing ->
                        Ok (List.reverse joining.done)

                    Just c ->
                        if joining.depth > 0 then
                            Err ("line " ++ String.fromInt c.line ++ ": unclosed bracket at end of file")

                        else
                            Ok (List.reverse (c :: joining.done))
            )


{-| Where in the source each logical line starts: the number of its first
physical line, for each in order. (The text the grammar reads has an end
of line mark for each, so the nth mark closes the line that starts here.)
-}
lineNumbers : String -> List Int
lineNumbers source =
    logicalLines source
        |> Result.map (List.map .line)
        |> Result.withDefault []


{-| The text the grammar reads.
-}
preprocess : String -> Result String String
preprocess source =
    logicalLines source
        |> Result.andThen
            (\lines ->
                let
                    step line so =
                        so
                            |> Result.andThen
                                (\( stack, out ) ->
                                    let
                                        top =
                                            Maybe.withDefault 0 (List.head stack)
                                    in
                                    if line.indent > top then
                                        Ok ( line.indent :: stack, line.text :: String.fromChar indent :: out )

                                    else
                                        let
                                            kept =
                                                dropWhile (\level -> line.indent < level) stack

                                            closed =
                                                String.repeat (List.length stack - List.length kept) (String.fromChar dedent)
                                        in
                                        if List.head kept /= Just line.indent then
                                            Err ("line " ++ String.fromInt line.line ++ ": inconsistent indentation (column " ++ String.fromInt line.indent ++ ")")

                                        else
                                            Ok ( kept, line.text :: closed :: out )
                                )
                                |> Result.map (\( stack, out ) -> ( stack, String.fromChar eol :: out ))
                in
                List.foldl step (Ok ( [ 0 ], [] )) lines
                    |> Result.map
                        (\( stack, out ) ->
                            String.concat (List.reverse out) ++ String.repeat (List.length stack - 1) (String.fromChar dedent)
                        )
            )

module Nile.Preprocess exposing (Prepared, dedent, eol, indent, isMark, preprocess)

{-| Nile's layout made plain for the grammar: physical lines are joined into
logical ones (inside brackets, or after a line that ends with →), `--`
comments go, and indentation becomes three marks: the end of a logical line,
an indent and a dedent.
-}


{-| The text the grammar reads, and where in the source each of its logical
lines starts: the number of its first physical line, for each in order.
-}
type alias Prepared =
    { text : String
    , lineStarts : List Int
    }


preprocess : String -> Result String Prepared
preprocess source =
    logicalLines source
        |> Result.andThen
            (\lines ->
                marked lines
                    |> Result.map (\text -> { text = text, lineStarts = List.map .line lines })
            )



-- THE MARKS


eol : Char
eol =
    '\u{0001}'


indent : Char
indent =
    '\u{0002}'


dedent : Char
dedent =
    '\u{0003}'


{-| No source may hold a mark, nor the null character, which is what the
grammar sees past the end of its text.
-}
isMark : Char -> Bool
isMark char =
    Char.toCode char <= 3


marks : Int -> Char -> String
marks count mark =
    String.repeat count (String.fromChar mark)



-- LOGICAL LINES


type alias Logical =
    { indent : Int
    , text : String
    , line : Int
    }


{-| A line of the source without its comment or the spaces at its end, and
its number.
-}
type alias Physical =
    { number : Int
    , text : String
    }


{-| The lines read so far: those that are whole, latest first, and the one
still being joined, with how many brackets are open in it.
-}
type alias Joining =
    { current : Maybe Logical
    , depth : Int
    , done : List Logical
    }


logicalLines : String -> Result String (List Logical)
logicalLines source =
    String.split "\n" source
        |> List.indexedMap (\index text -> { number = index + 1, text = trimRight (uncommented text) })
        |> foldOrStop join { current = Nothing, depth = 0, done = [] }
        |> Result.andThen joined


{-| The lines read so far, once one more physical line is read. A blank
line between logical lines is passed over.
-}
join : Physical -> Joining -> Result String Joining
join physical joining =
    let
        depth =
            joining.depth + opened physical.text
    in
    if physical.text == "" && joining.current == Nothing then
        Ok joining

    else if String.any isMark physical.text then
        Err (atLine physical.number "source contains reserved control characters")

    else if depth < 0 then
        Err (atLine physical.number "unbalanced brackets")

    else
        Ok (withLine (extended physical joining.current) depth joining)


{-| The line being joined, with a physical line on its end. If none is
being joined the physical line starts one, indented as it is.
-}
extended : Physical -> Maybe Logical -> Logical
extended physical current =
    let
        text =
            trimLeft physical.text
    in
    case current of
        Nothing ->
            { indent = String.length physical.text - String.length text, text = text, line = physical.number }

        Just unfinished ->
            { unfinished | text = unfinished.text ++ " " ++ text }


{-| The lines read so far, given the line being joined as it is now and how
many brackets are open in it. That line is whole unless a bracket is open
or it ends with →.
-}
withLine : Logical -> Int -> Joining -> Joining
withLine line depth joining =
    if depth > 0 || String.endsWith "→" line.text then
        { joining | current = Just line, depth = depth }

    else
        { current = Nothing, depth = depth, done = line :: joining.done }


joined : Joining -> Result String (List Logical)
joined joining =
    case joining.current of
        Nothing ->
            Ok (List.reverse joining.done)

        Just unfinished ->
            if joining.depth > 0 then
                Err (atLine unfinished.line "unclosed bracket at end of file")

            else
                Ok (List.reverse (unfinished :: joining.done))


{-| How many more brackets a text opens than it closes.
-}
opened : String -> Int
opened text =
    let
        count brackets =
            String.length (String.filter (\char -> List.member char brackets) text)
    in
    count [ '(', '[', '{' ] - count [ ')', ']', '}' ]


uncommented : String -> String
uncommented line =
    case String.indexes "--" line of
        at :: _ ->
            String.left at line

        [] ->
            line


whitespace : Char -> Bool
whitespace char =
    char == ' ' || char == '\t' || char == '\u{000D}' || char == '\u{000C}' || char == '\u{000B}' || char == '\u{00A0}'


trimLeft : String -> String
trimLeft text =
    String.fromList (dropWhile whitespace (String.toList text))


trimRight : String -> String
trimRight text =
    String.reverse (trimLeft (String.reverse text))



-- INDENTATION


{-| The text so far, and the indentation of each block open at its end,
innermost first. The margin is always open.
-}
type alias Marking =
    { text : String
    , open : List Int
    }


{-| The lines as one text: each ends with an end of line mark, an indent
mark comes where a block opens and a dedent mark for each that closes.
-}
marked : List Logical -> Result String String
marked lines =
    foldOrStop markLine { text = "", open = [ 0 ] } lines
        |> Result.map (\marking -> marking.text ++ marks (List.length marking.open - 1) dedent)


markLine : Logical -> Marking -> Result String Marking
markLine line marking =
    let
        innermost =
            Maybe.withDefault 0 (List.head marking.open)

        stillOpen =
            dropWhile (\level -> line.indent < level) marking.open

        closed =
            List.length marking.open - List.length stillOpen
    in
    if line.indent > innermost then
        Ok { text = marking.text ++ marks 1 indent ++ line.text ++ marks 1 eol, open = line.indent :: marking.open }

    else if List.head stillOpen /= Just line.indent then
        Err (atLine line.line ("inconsistent indentation (column " ++ String.fromInt line.indent ++ ")"))

    else
        Ok { text = marking.text ++ marks closed dedent ++ line.text ++ marks 1 eol, open = stillOpen }



-- HELPERS


atLine : Int -> String -> String
atLine number complaint =
    "line " ++ String.fromInt number ++ ": " ++ complaint


{-| A fold that stops at the first step that cannot be taken.
-}
foldOrStop : (a -> b -> Result e b) -> b -> List a -> Result e b
foldOrStop step state items =
    case items of
        [] ->
            Ok state

        item :: rest ->
            case step item state of
                Ok next ->
                    foldOrStop step next rest

                Err why ->
                    Err why


dropWhile : (a -> Bool) -> List a -> List a
dropWhile drop list =
    case list of
        first :: rest ->
            if drop first then
                dropWhile drop rest

            else
                list

        [] ->
            []

module Mooi.Lex exposing (Token(..), lex, show)

{-| mooi's text as tokens.

A line that starts at the margin starts a definition, and a `Paragraph`
token marks each. `--` starts a comment. A node is a name with `{` hard
against it. Text between ⟦ and ⟧ is kept whole, as a `Quote`: it is a piece
of the language being defined, written in that language's own way, and
Mooi.Notation says what it stands for, and reads the lines `a, b ∈ Kind`
that declare the letters used between them. A line at the margin of the form
`name : …` says what kind of thing a definition takes and gives; it is for
the reader, and is passed over. With indented lines below it, it is a
heading: each of them is a clause of `name`, written without the name. An
argument the heading gives a name, as `(Scope as here)`, is left out of the
clauses too, and has that name in every one of them.

-}


type Token
    = Name String
    | NodeOpen String -- name{
    | Number Float
    | Text String
    | Sym String
    | Quote String -- ⟦ … ⟧, as written
    | Paragraph


lex : String -> Result String (List Token)
lex source =
    case List.filterMap namedTooLate (String.lines source) of
        [] ->
            tokens (String.toList (layout source)) []

        why :: _ ->
            Err why


show : Token -> String
show token =
    case token of
        Name written ->
            "'" ++ written ++ "'"

        NodeOpen written ->
            "'" ++ written ++ "{'"

        Number n ->
            String.fromFloat n

        Text written ->
            "\"" ++ written ++ "\""

        Sym written ->
            "'" ++ written ++ "'"

        Quote written ->
            "⟦ " ++ written ++ " ⟧"

        Paragraph ->
            "a new definition"



-- LAYOUT


{-| The text with a ¶ before each line that starts a definition, and
without the lines that say what kind of thing a definition is.

A definition starts at the margin. Under a heading, which is a line
`name : …` with indented lines below it, each line indented as the first is
starts a definition too, with the heading's name put before it, and after
the name the arguments the heading names.

-}
layout : String -> String
layout source =
    String.lines source
        |> List.foldl laidOut { heading = Nothing, lines = [] }
        |> .lines
        |> List.reverse
        |> String.join "\n"


{-| The heading the lines being read are under: the name it gives, the
arguments it names, and how far its definitions are indented, once the
first of them has been seen.
-}
type alias Heading =
    { name : String
    , said : List String
    , indent : Maybe Int
    }


type alias Layout =
    { heading : Maybe Heading
    , lines : List String -- the last first
    }


laidOut : String -> Layout -> Layout
laidOut line layout_ =
    case headingOn line of
        Just heading ->
            { heading = Just heading, lines = "" :: layout_.lines }

        Nothing ->
            if startsAtMargin line then
                { heading = Nothing, lines = ("¶ " ++ line) :: layout_.lines }

            else
                indented line layout_


{-| A line that does not start at the margin. It is more of the definition
before it, unless there is a heading over it.
-}
indented : String -> Layout -> Layout
indented line layout_ =
    case layout_.heading of
        Just heading ->
            if isBlank line then
                { layout_ | lines = line :: layout_.lines }

            else
                under heading line layout_

        Nothing ->
            { layout_ | lines = line :: layout_.lines }


{-| An indented line under a heading: one of its definitions, or more of
the one before, if it is indented further than they are.
-}
under : Heading -> String -> Layout -> Layout
under heading line layout_ =
    if indentOf line <= Maybe.withDefault (indentOf line) heading.indent then
        { heading = Just { heading | indent = Just (indentOf line) }
        , lines = ("¶ " ++ String.join " " (heading.name :: heading.said) ++ " " ++ line) :: layout_.lines
        }

    else
        { layout_ | lines = line :: layout_.lines }


{-| A line starts a definition if it starts at the margin and is not a
comment.
-}
startsAtMargin : String -> Bool
startsAtMargin line =
    case String.uncons line of
        Just ( first, _ ) ->
            not (isSpace first || first == '-')

        Nothing ->
            False


{-| A line with nothing on it but, perhaps, a comment.
-}
isBlank : String -> Bool
isBlank line =
    String.isEmpty (String.trim line) || String.startsWith "--" (String.trim line)


indentOf : String -> Int
indentOf line =
    String.length line - String.length (String.trimLeft line)


{-| `expr : Expr → Env → Value`: a name at the margin, then a colon.
-}
headingOn : String -> Maybe Heading
headingOn line =
    case String.words line of
        word :: ":" :: kinds ->
            if String.left 1 line /= " " && String.all nameChar word then
                Just { name = word, said = List.filterMap identity (leading (namesGiven kinds)), indent = Nothing }

            else
                Nothing

        _ ->
            Nothing


{-| For each argument of a heading, in order, the name it is given, if it
is given one: `(Scope as here) → Stage → Stream → Stages` gives `here` to
the first of its three. What is after the last arrow is no argument.
-}
namesGiven : List String -> List (Maybe String)
namesGiven kinds =
    String.split "→" (String.join " " kinds)
        |> List.map nameGiven
        |> List.reverse
        |> List.drop 1
        |> List.reverse


{-| `(Scope as here)` gives the name `here`.
-}
nameGiven : String -> Maybe String
nameGiven kind =
    case List.reverse (String.words (String.trim kind)) of
        last :: "as" :: _ :: _ ->
            if String.startsWith "(" (String.trim kind) && String.endsWith ")" last then
                Just (String.dropRight 1 last)

            else
                Nothing

        _ ->
            Nothing


{-| The names at the front of a heading's arguments, up to the first
argument that has none.
-}
leading : List (Maybe String) -> List (Maybe String)
leading names =
    Tuple.first (span (\name_ -> name_ /= Nothing) names)


{-| What is wrong with a heading that names an argument after one it does
not name. The names are put first in each clause, so only the first
arguments can have them.
-}
namedTooLate : String -> Maybe String
namedTooLate line =
    case ( headingOn line, String.words line ) of
        ( Just heading, _ :: _ :: kinds ) ->
            List.drop (List.length heading.said) (namesGiven kinds)
                |> List.filterMap identity
                |> List.head
                |> Maybe.map (\late -> "mooi: the heading of '" ++ heading.name ++ "' names '" ++ late ++ "' after an argument it does not name; only its first arguments can be named")

        _ ->
            Nothing



-- TOKENS


tokens : List Char -> List Token -> Result String (List Token)
tokens chars done =
    case unspaced chars of
        [] ->
            Ok (List.reverse done)

        first :: rest ->
            case nextToken first rest of
                Ok ( found, after ) ->
                    tokens after (found :: done)

                Err why ->
                    Err why


{-| What is left when the spaces and comments at the front are passed over.
-}
unspaced : List Char -> List Char
unspaced chars =
    case chars of
        '-' :: '-' :: comment ->
            unspaced (Tuple.second (span (\c -> c /= '\n') comment))

        first :: rest ->
            if isSpace first then
                unspaced rest

            else
                chars

        [] ->
            []


{-| The token that starts with a character, and the text after the token.
-}
nextToken : Char -> List Char -> Result String ( Token, List Char )
nextToken first rest =
    if first == '¶' then
        Ok ( Paragraph, rest )

    else if first == '⟦' then
        quote rest

    else if first == '∈' then
        Ok ( Sym "∈", rest )

    else if first == '"' then
        text rest

    else if Char.isDigit first then
        number (first :: rest)

    else if nameStart first then
        name (first :: rest)

    else
        symbol symbols (first :: rest)
            |> Result.fromMaybe ("mooi: unexpected '" ++ String.fromChar first ++ "'")


quote : List Char -> Result String ( Token, List Char )
quote afterOpening =
    case upTo '⟧' afterOpening of
        Just ( written, after ) ->
            Ok ( Quote (String.trim written), after )

        Nothing ->
            Err "mooi: a ⟦ is not closed by a ⟧"


text : List Char -> Result String ( Token, List Char )
text afterOpening =
    case upTo '"' afterOpening of
        Just ( written, after ) ->
            Ok ( Text written, after )

        Nothing ->
            Err "mooi: a string is not closed"


{-| The text before a closing character, and the text after it.
-}
upTo : Char -> List Char -> Maybe ( String, List Char )
upTo closing chars =
    case span (\c -> c /= closing) chars of
        ( inside, _ :: after ) ->
            Just ( String.fromList inside, after )

        ( _, [] ) ->
            Nothing


number : List Char -> Result String ( Token, List Char )
number chars =
    let
        ( whole, afterWhole ) =
            span Char.isDigit chars

        ( fraction, after ) =
            fractionAt afterWhole
    in
    case String.toFloat (String.fromList (whole ++ fraction)) of
        Just n ->
            Ok ( Number n, after )

        Nothing ->
            Err "mooi: a number is not one"


{-| A point and the digits after it. A point with no digit after it is no
part of the number.
-}
fractionAt : List Char -> ( List Char, List Char )
fractionAt chars =
    case chars of
        '.' :: digit :: _ ->
            if Char.isDigit digit then
                Tuple.mapFirst ((::) '.') (span Char.isDigit (List.drop 1 chars))

            else
                ( [], chars )

        _ ->
            ( [], chars )


name : List Char -> Result String ( Token, List Char )
name chars =
    case span nameChar chars of
        ( letters, '{' :: after ) ->
            Ok ( NodeOpen (String.fromList letters), after )

        ( letters, after ) ->
            Ok ( Name (String.fromList letters), after )


{-| The longer before the shorter, as the first that fits is taken.
-}
symbols : List String
symbols =
    List.concat
        [ [ "..." ]
        , [ "->", "|>", "??", "||", "&&", "==", "!=", "<=", ">=", "++" ]
        , [ "(", ")", "[", "]", "{", "}", ",", "=", "|", "@", "\\", ";", "<", ">", "+", "-", "*", "/", ".", ":" ]
        ]


{-| The first of the candidates that the text starts with.
-}
symbol : List String -> List Char -> Maybe ( Token, List Char )
symbol candidates chars =
    case candidates of
        [] ->
            Nothing

        candidate :: others ->
            let
                length =
                    String.length candidate
            in
            if String.fromList (List.take length chars) == candidate then
                Just ( Sym candidate, List.drop length chars )

            else
                symbol others chars



-- CHARACTERS


isSpace : Char -> Bool
isSpace c =
    c == ' ' || c == '\t' || c == '\n' || c == '\u{000D}'


{-| A letter of any alphabet. `Char.isAlpha` knows only A to Z; beyond
those, a letter is taken to be what has an upper and a lower case.
-}
isLetter : Char -> Bool
isLetter c =
    Char.isAlpha c || (Char.toCode c > 127 && Char.toUpper c /= Char.toLower c)


nameStart : Char -> Bool
nameStart c =
    isLetter c || c == '_'


nameChar : Char -> Bool
nameChar c =
    isLetter c || Char.isDigit c || c == '_' || c == '\''


{-| The items at the front of a list that are to be kept, and the rest.
-}
span : (a -> Bool) -> List a -> ( List a, List a )
span keep list =
    spanHelp keep list []


spanHelp : (a -> Bool) -> List a -> List a -> ( List a, List a )
spanHelp keep list taken =
    case list of
        x :: rest ->
            if keep x then
                spanHelp keep rest (x :: taken)

            else
                ( List.reverse taken, list )

        [] ->
            ( List.reverse taken, [] )

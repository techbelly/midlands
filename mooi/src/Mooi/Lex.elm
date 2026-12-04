module Mooi.Lex exposing (Token(..), headings, lex, show)

{-| mooi's text as tokens.

A line that starts at the margin starts a definition, and a `Paragraph`
token marks each. `--` starts a comment. A node is a name with `{` hard
against it. Text between ⟦ and ⟧ is kept whole, as a `Quote`: it is a piece
of the language being defined, written in that language's own way, and
Mooi.Notation says what it stands for, and reads the lines `a, b ∈ Kind`
that declare the letters used between them. A line at the margin of the form
`name : …` says what kind of thing a definition takes and gives; it is for
the reader, and is passed over. With indented lines below it, it is a
heading: each of them is a clause of `name`, written without the name. A
heading may have parameters, written as a Nile kernel's are:
`stage (here : Scope) : Stage → Stream → Stages`. They are the first
arguments of `name`, left out of the clauses and in scope in each of them.
The parameters and the arrows say how many arguments `name` takes, and of
what kinds, and `headings` gives that for whoever loads the definitions to
hold them to (Mooi.Heading).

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
    tokens (String.toList (layout source)) []


{-| Each name a text has a heading for, with how many parameters the
heading gives it and the kinds of what it takes after them.
-}
headings : String -> List { name : String, parameters : Int, kinds : List String }
headings source =
    List.filterMap headingOn (String.lines source)
        |> List.map (\heading -> { name = heading.name, parameters = List.length heading.parameters, kinds = heading.kinds })


show : Token -> String
show token =
    case token of
        Name written ->
            "'" ++ written ++ "'"

        NodeOpen written ->
            "'" ++ written ++ "{'"

        Number value ->
            String.fromFloat value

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
the name the heading's parameters.

-}
layout : String -> String
layout source =
    String.lines source
        |> List.foldl laidOut { heading = Nothing, lines = [] }
        |> .lines
        |> List.reverse
        |> String.join "\n"


{-| The heading the lines being read are under: the name it gives, its
parameters, the kinds of what the name takes after them, and how far its
definitions are indented, once the first of them has been seen.
-}
type alias Heading =
    { name : String
    , parameters : List String
    , kinds : List String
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
        , lines = ("¶ " ++ String.join " " (heading.name :: heading.parameters) ++ " " ++ line) :: layout_.lines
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


{-| `expr : Expr → Env → Value`: a name at the margin, then its parameters,
if it has any, each as `(here : Scope)`, then a colon and the kinds of what
it takes and gives: a kind for each thing it takes, an arrow after each,
and last the kind of what it gives.
-}
headingOn : String -> Maybe Heading
headingOn line =
    case span nameChar (String.toList line) of
        ( [], _ ) ->
            Nothing

        ( name_, after ) ->
            parametersAndKinds (String.fromList after)
                |> Maybe.map
                    (\( parameters, kinds ) ->
                        { name = String.fromList name_
                        , parameters = parameters
                        , kinds = kindsTaken kinds
                        , indent = Nothing
                        }
                    )


{-| The parameters written before a heading's colon and the kinds written
after it, or nothing if the text is not parameters and then a colon. A
`::=` is not a colon.
-}
parametersAndKinds : String -> Maybe ( List String, String )
parametersAndKinds written =
    let
        text_ =
            String.trimLeft written
    in
    if String.startsWith "(" text_ then
        Maybe.map2 (\first ( others, kinds ) -> ( first :: others, kinds ))
            (parameter (String.dropLeft 1 text_))
            (afterClosing text_ |> Maybe.andThen parametersAndKinds)

    else if text_ == ":" || String.startsWith ": " text_ then
        Just ( [], String.dropLeft 1 text_ )

    else
        Nothing


{-| The kinds of what a heading's name takes: each piece written before
an arrow. What is after the last arrow is what the name gives. An arrow
between brackets belongs to an argument that is itself a function, and a
comment after the kinds is passed over.
-}
kindsTaken : String -> List String
kindsTaken written =
    let
        pieces =
            String.split "--" written
                |> List.head
                |> Maybe.withDefault ""
                |> String.replace "->" "→"
                |> String.foldl kindRead { depth = 0, before = [], piece = "" }
                |> .before
    in
    List.map String.trim (List.reverse pieces)


{-| A character of a heading's kinds: an arrow outside brackets ends a
piece.
-}
kindRead : Char -> { depth : Int, before : List String, piece : String } -> { depth : Int, before : List String, piece : String }
kindRead char read =
    if char == '→' && read.depth == 0 then
        { read | before = read.piece :: read.before, piece = "" }

    else if char == '(' then
        { read | depth = read.depth + 1, piece = read.piece ++ "(" }

    else if char == ')' then
        { read | depth = read.depth - 1, piece = read.piece ++ ")" }

    else
        { read | piece = read.piece ++ String.fromChar char }


{-| `here : Scope)` is the parameter `here`.
-}
parameter : String -> Maybe String
parameter written =
    case String.words written of
        name_ :: ":" :: _ :: _ ->
            if String.all nameChar name_ then
                Just name_

            else
                Nothing

        _ ->
            Nothing


afterClosing : String -> Maybe String
afterClosing written =
    List.head (String.indexes ")" written)
        |> Maybe.map (\closing -> String.dropLeft (closing + 1) written)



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
            unspaced (Tuple.second (span (\char -> char /= '\n') comment))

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
    case span (\char -> char /= closing) chars of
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
        Just value ->
            Ok ( Number value, after )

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
isSpace char =
    char == ' ' || char == '\t' || char == '\n' || char == '\u{000D}'


{-| A letter of any alphabet. `Char.isAlpha` knows only A to Z; beyond
those, a letter is taken to be what has an upper and a lower case.
-}
isLetter : Char -> Bool
isLetter char =
    Char.isAlpha char || (Char.toCode char > 127 && Char.toUpper char /= Char.toLower char)


nameStart : Char -> Bool
nameStart char =
    isLetter char || char == '_'


nameChar : Char -> Bool
nameChar char =
    isLetter char || Char.isDigit char || char == '_' || char == '\''


{-| The items at the front of a list that are to be kept, and the rest.
-}
span : (a -> Bool) -> List a -> ( List a, List a )
span keep list =
    spanHelp keep list []


spanHelp : (a -> Bool) -> List a -> List a -> ( List a, List a )
spanHelp keep list taken =
    case list of
        first :: rest ->
            if keep first then
                spanHelp keep rest (first :: taken)

            else
                ( List.reverse taken, list )

        [] ->
            ( List.reverse taken, [] )

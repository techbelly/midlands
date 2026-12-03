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
The parameters and the arrows say how many arguments `name` takes, and
`headings` gives that count for whoever loads the definitions to hold them
to. The kinds themselves are not checked.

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


{-| Each name a text has a heading for, and how many arguments the heading
says it takes.
-}
headings : String -> List { name : String, takes : Int }
headings source =
    List.filterMap headingOn (String.lines source)
        |> List.map (\heading -> { name = heading.name, takes = heading.takes })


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
parameters, how many arguments it says the name takes, and how far its
definitions are indented, once the first of them has been seen.
-}
type alias Heading =
    { name : String
    , parameters : List String
    , takes : Int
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
it takes and gives. It takes its parameters and then one thing for each
arrow.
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
                        , takes = List.length parameters + arrows kinds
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


{-| How many arrows the kinds of a heading have, not counting those between
brackets, which belong to an argument that is itself a function, nor any in
a comment after the kinds.
-}
arrows : String -> Int
arrows kinds =
    String.split "--" kinds
        |> List.head
        |> Maybe.withDefault ""
        |> String.replace "->" "→"
        |> String.foldl arrowCounted { depth = 0, found = 0 }
        |> .found


arrowCounted : Char -> { depth : Int, found : Int } -> { depth : Int, found : Int }
arrowCounted c count =
    if c == '(' then
        { count | depth = count.depth + 1 }

    else if c == ')' then
        { count | depth = count.depth - 1 }

    else if c == '→' && count.depth == 0 then
        { count | found = count.found + 1 }

    else
        count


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

module Mooi.Lex exposing (Token(..), headings, lex, show)


type Token
    = Name String
    | NodeOpen String
    | Number Float
    | Text String
    | Sym String
    | Quote String
    | Paragraph


lex : String -> Result String (List Token)
lex source =
    tokens (String.toList (layout source)) []


{-| Each name a text has a heading for, how many parameters it has there, and the kinds it then takes.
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


{-| The text with a ¶ before each definition, a heading's name put before each of the lines under it.
-}
layout : String -> String
layout source =
    String.lines source
        |> List.foldl laidOut { heading = Nothing, lines = [] }
        |> .lines
        |> List.reverse
        |> String.join "\n"


type alias Heading =
    { name : String
    , parameters : List String
    , kinds : List String
    , indent : Maybe Int
    }


type alias Layout =
    { heading : Maybe Heading
    , lines : List String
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


under : Heading -> String -> Layout -> Layout
under heading line layout_ =
    if indentOf line <= Maybe.withDefault (indentOf line) heading.indent then
        { heading = Just { heading | indent = Just (indentOf line) }
        , lines = ("¶ " ++ String.join " " (heading.name :: heading.parameters) ++ " " ++ line) :: layout_.lines
        }

    else
        { layout_ | lines = line :: layout_.lines }


{-| Whether a line starts at the margin and is not a comment.
-}
startsAtMargin : String -> Bool
startsAtMargin line =
    case String.uncons line of
        Just ( first, _ ) ->
            not (isSpace first || first == '-')

        Nothing ->
            False


isBlank : String -> Bool
isBlank line =
    String.isEmpty (String.trim line) || String.startsWith "--" (String.trim line)


indentOf : String -> Int
indentOf line =
    String.length line - String.length (String.trimLeft line)


{-| The heading a line is, if it is one: `expr (here : Scope) : Expr → Env → Value`.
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


{-| The kinds of what a heading's name takes: each piece written before an arrow.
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


{-| A point and the digits after it, and the rest; a point with no digit after it is no part.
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


isSpace : Char -> Bool
isSpace char =
    char == ' ' || char == '\t' || char == '\n' || char == '\u{000D}'


{-| A letter of any alphabet: beyond A to Z, what has an upper and a lower case.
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

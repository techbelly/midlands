module Mooi.Lex exposing (Token(..), lex, show)

{-| mooi's text as tokens.

A line that starts at the margin starts a definition, and a `Paragraph`
token marks each. `--` starts a comment. A node is a name with `{` hard
against it. Text between ⟦ and ⟧ is kept whole, as a `Quote`: it is a piece
of the language being defined, written in that language's own way, and
Mooi.Notation says what it stands for. A line at the margin of the form
`name : …` says what kind of thing a definition takes and gives; it is for
the reader, and is passed over.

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


isLetter : Char -> Bool
isLetter c =
    Char.isAlpha c || (Char.toCode c > 127 && Char.toUpper c /= Char.toLower c)


nameStart : Char -> Bool
nameStart c =
    isLetter c || c == '_'


nameChar : Char -> Bool
nameChar c =
    isLetter c || Char.isDigit c || c == '_' || c == '\''


symbols : List String
symbols =
    [ "...", "->", "|>", "??", "||", "&&", "==", "!=", "<=", ">=", "++", "(", ")", "[", "]", "{", "}", ",", "=", "|", "@", "\\", ";", "<", ">", "+", "-", "*", "/", ".", ":" ]


{-| A line starting at column 0 (but for the first, and for comments) starts
a definition.
-}
layout : String -> String
layout src =
    String.lines src
        |> List.indexedMap
            (\i line ->
                case String.uncons line of
                    Just ( c, _ ) ->
                        if isSignature line then
                            ""

                        else if i > 0 && not (c == ' ' || c == '\t' || c == '\u{000D}' || c == '-') then
                            "¶ " ++ line

                        else
                            line

                    Nothing ->
                        line
            )
        |> String.join "\n"


{-| `expr : Expr → Env → Value`: a name at the margin, then a colon.
-}
isSignature : String -> Bool
isSignature line =
    case String.words line of
        name :: ":" :: _ ->
            String.left 1 line /= " " && String.all nameChar name

        _ ->
            False


tokens : List Char -> List Token -> Result String (List Token)
tokens chars done =
    case chars of
        [] ->
            Ok (List.reverse done)

        c :: rest ->
            if c == ' ' || c == '\n' || c == '\t' || c == '\u{000D}' then
                tokens rest done

            else if c == '¶' then
                tokens rest (Paragraph :: done)

            else if c == '-' && List.head rest == Just '-' then
                tokens (dropWhile (\x -> x /= '\n') rest) done

            else if c == '⟦' then
                let
                    ( inside, after ) =
                        span (\x -> x /= '⟧') rest
                in
                case after of
                    _ :: more ->
                        tokens more (Quote (String.trim (String.fromList inside)) :: done)

                    [] ->
                        Err "mooi: a ⟦ is not closed by a ⟧"

            else if c == '"' then
                let
                    ( inside, after ) =
                        span (\x -> x /= '"') rest
                in
                case after of
                    _ :: more ->
                        tokens more (Text (String.fromList inside) :: done)

                    [] ->
                        Err "mooi: a string is not closed"

            else if Char.isDigit c then
                let
                    ( whole, after ) =
                        span Char.isDigit chars

                    ( digits, more ) =
                        case after of
                            '.' :: d :: _ ->
                                if Char.isDigit d then
                                    let
                                        ( fraction, beyond ) =
                                            span Char.isDigit (List.drop 1 after)
                                    in
                                    ( whole ++ ('.' :: fraction), beyond )

                                else
                                    ( whole, after )

                            _ ->
                                ( whole, after )
                in
                case String.toFloat (String.fromList digits) of
                    Just n ->
                        tokens more (Number n :: done)

                    Nothing ->
                        Err "mooi: a number is not one"

            else if nameStart c then
                let
                    ( name, after ) =
                        span nameChar chars
                in
                case after of
                    '{' :: more ->
                        tokens more (NodeOpen (String.fromList name) :: done)

                    _ ->
                        tokens after (Name (String.fromList name) :: done)

            else
                case firstSymbol chars symbols of
                    Just ( sym, after ) ->
                        tokens after (Sym sym :: done)

                    Nothing ->
                        Err ("mooi: unexpected '" ++ String.fromChar c ++ "'")


firstSymbol : List Char -> List String -> Maybe ( String, List Char )
firstSymbol chars candidates =
    case candidates of
        [] ->
            Nothing

        sym :: others ->
            let
                n =
                    String.length sym
            in
            if String.fromList (List.take n chars) == sym then
                Just ( sym, List.drop n chars )

            else
                firstSymbol chars others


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


show : Token -> String
show t =
    case t of
        Name n ->
            "'" ++ n ++ "'"

        NodeOpen n ->
            "'" ++ n ++ "{'"

        Number n ->
            String.fromFloat n

        Text s ->
            "\"" ++ s ++ "\""

        Sym s ->
            "'" ++ s ++ "'"

        Quote q ->
            "⟦ " ++ q ++ " ⟧"

        Paragraph ->
            "a new definition"

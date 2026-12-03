module Mooi.Notation exposing (expand)

{-| Notations: the language being defined, written its own way.

A set of equations about a language is easier to read when the language is
on the page. So a file may say how it will write that language's pieces,

    ⟦ a op b ⟧ = binOp{op: op, left: a, right: b}
    ⟦ x = e ⟧  = decl{name: x, type: null, value: e}

and from then on use the left side wherever the right could stand, in a
pattern or in an expression:

    expr ⟦ a op b ⟧ ρ = apply op [expr a ρ, expr b ρ]

The letters that the right side binds (`a`, `op`, `b`) are places for any
piece; everything else between the brackets (`=`, `>>`, `if`) is itself. A
use may put other letters in the places, or a number (`⟦ a + 0 ⟧`), as long
as only one notation has that shape: `⟦ n ⟧` for a number and `⟦ x ⟧` for a
name have the same shape, so each must be written with its own letter.

Nothing here knows the language written. A notation is an abbreviation,
and it is spelled out before the equations are read: this module takes the
tokens of a file and gives them back without a ⟦ in them.

-}

import Dict exposing (Dict)
import Mooi.Lex as Lex exposing (Token(..))
import Mooi.Syntax exposing (Lit(..), Pat(..))


{-| The tokens of a file with its notations taken out and every ⟦ … ⟧
replaced by what it stands for. It is given the way to read a pattern,
which is what a notation's right side is.
-}
expand : (List Token -> Result String ( Pat, List Token )) -> List Token -> Result String (List Token)
expand readPattern tokens =
    let
        paragraphs =
            split tokens
    in
    declared readPattern paragraphs
        |> Result.andThen
            (\notations ->
                List.filter (\paragraph -> not (declares paragraph)) paragraphs
                    |> each (spelledOut notations)
                    |> Result.map (List.intersperse [ Paragraph ] >> List.concat)
            )



-- NOTATIONS


{-| One way of writing: its words as written, which of them are places, and
what it stands for.
-}
type alias Notation =
    { words : List String
    , places : List String
    , stands : Pat
    }


{-| A definition that starts `⟦ … ⟧ =` declares a notation.
-}
declares : List Token -> Bool
declares paragraph =
    case paragraph of
        (Quote _) :: (Sym "=") :: _ ->
            True

        _ ->
            False


declared : (List Token -> Result String ( Pat, List Token )) -> List (List Token) -> Result String (List Notation)
declared readPattern paragraphs =
    List.filter declares paragraphs
        |> each
            (\paragraph ->
                case paragraph of
                    (Quote written) :: (Sym "=") :: rightSide ->
                        case readPattern rightSide of
                            Ok ( stands, [] ) ->
                                Ok { words = words written, places = namesIn stands, stands = stands }

                            Ok ( _, extra :: _ ) ->
                                Err ("mooi: ⟦ " ++ written ++ " ⟧ stands for one pattern, and " ++ Lex.show extra ++ " comes after it")

                            Err why ->
                                Err why

                    _ ->
                        Err "mooi: a notation is ⟦ … ⟧ = what it stands for"
            )


{-| What is between the brackets, word by word: a name or a number is a
word, and so is every other mark by itself.
-}
words : String -> List String
words written =
    let
        add c ( current, done ) =
            if c == ' ' || c == '\n' || c == '\t' then
                ( "", close current done )

            else if Char.isAlphaNum c || c == '_' then
                ( current ++ String.fromChar c, done )

            else
                ( "", String.fromChar c :: close current done )

        close current done =
            if current == "" then
                done

            else
                current :: done

        ( last, all ) =
            String.foldl add ( "", [] ) written
    in
    List.reverse (close last all)


{-| The names a pattern binds.
-}
namesIn : Pat -> List String
namesIn pat =
    case pat of
        PVar name ->
            [ name ]

        PAs name inner ->
            name :: namesIn inner

        PNode _ fields ->
            List.concatMap (\( _, inner ) -> namesIn inner) fields

        PList items rest ->
            List.concatMap namesIn items ++ Maybe.withDefault [] (Maybe.map List.singleton rest)

        PWild ->
            []

        PLit _ ->
            []



-- USES


{-| A definition with each ⟦ … ⟧ in it replaced.
-}
spelledOut : List Notation -> List Token -> Result String (List Token)
spelledOut notations paragraph =
    each
        (\token ->
            case token of
                Quote written ->
                    meant notations written

                _ ->
                    Ok [ token ]
        )
        paragraph
        |> Result.map List.concat


{-| What a ⟦ … ⟧ stands for, as tokens. A notation written with the same
letters is the one meant. Failing that, the one notation of the same shape
is, with the letters used here in its places.
-}
meant : List Notation -> String -> Result String (List Token)
meant notations written =
    let
        used =
            words written

        exactly =
            List.filter (\notation -> notation.words == used) notations

        shaped =
            List.filterMap (\notation -> Maybe.map (Tuple.pair notation) (lettersFor notation used)) notations
    in
    case ( exactly, shaped ) of
        ( notation :: _, _ ) ->
            Ok (tokensOf Dict.empty notation.stands)

        ( [], [ ( notation, letters ) ] ) ->
            Ok (tokensOf letters notation.stands)

        ( [], [] ) ->
            Err ("mooi: nothing has said what ⟦ " ++ written ++ " ⟧ stands for")

        ( [], several ) ->
            Err
                ("mooi: ⟦ "
                    ++ written
                    ++ " ⟧ could be any of "
                    ++ String.join ", " (List.map (\( notation, _ ) -> "⟦ " ++ String.join " " notation.words ++ " ⟧") several)
                    ++ "; write it with the letters of the one meant"
                )


{-| If what is used has a notation's shape, what is put in each of its
places (a letter, or a number): its other words must be the same, and a
place must be given the same thing each time it comes.
-}
lettersFor : Notation -> List String -> Maybe (Dict String Token)
lettersFor notation used =
    let
        fit ( word, usedWord ) so =
            so
                |> Maybe.andThen
                    (\letters ->
                        if List.member word notation.places then
                            case Dict.get word letters of
                                Nothing ->
                                    Maybe.map (\token -> Dict.insert word token letters) (placed usedWord)

                                Just before ->
                                    if Just before == placed usedWord then
                                        so

                                    else
                                        Nothing

                        else if word == usedWord then
                            so

                        else
                            Nothing
                    )
    in
    if List.length notation.words /= List.length used then
        Nothing

    else
        List.foldl fit (Just Dict.empty) (List.map2 Tuple.pair notation.words used)


{-| A word that can stand in a place: a name, or a number.
-}
placed : String -> Maybe Token
placed word =
    case String.uncons word of
        Just ( first, _ ) ->
            if Char.isAlpha first || first == '_' then
                Just (Name word)

            else
                Maybe.map Number (String.toFloat word)

        Nothing ->
            Nothing


{-| A pattern written out as tokens again, with other letters for its names
where some are given. What it writes can be read as a pattern or as an
expression: a node, a list, a name and a literal are written the same way
in both.
-}
tokensOf : Dict String Token -> Pat -> List Token
tokensOf letters pat =
    let
        name written =
            Maybe.withDefault (Name written) (Dict.get written letters)

        commas =
            List.intersperse [ Sym "," ] >> List.concat
    in
    case pat of
        PVar written ->
            [ name written ]

        PAs written inner ->
            name written :: Sym "@" :: tokensOf letters inner

        PNode kind fields ->
            NodeOpen kind
                :: commas (List.map (\( field, inner ) -> Name field :: Sym ":" :: tokensOf letters inner) fields)
                ++ [ Sym "}" ]

        PList items rest ->
            Sym "["
                :: commas
                    (List.map (tokensOf letters) items
                        ++ (case rest of
                                Just written ->
                                    [ [ Sym "...", name written ] ]

                                Nothing ->
                                    []
                           )
                    )
                ++ [ Sym "]" ]

        PWild ->
            [ Name "_" ]

        PLit LNull ->
            [ Name "null" ]

        PLit (LBool True) ->
            [ Name "true" ]

        PLit (LBool False) ->
            [ Name "false" ]

        PLit (LNum n) ->
            [ Number n ]

        PLit (LStr s) ->
            [ Text s ]



-- HELPERS


{-| The tokens of a file, a definition at a time.
-}
split : List Token -> List (List Token)
split tokens =
    List.foldr
        (\token paragraphs ->
            case ( token, paragraphs ) of
                ( Paragraph, _ ) ->
                    [] :: paragraphs

                ( _, current :: rest ) ->
                    (token :: current) :: rest

                ( _, [] ) ->
                    [ [ token ] ]
        )
        [ [] ]
        tokens
        |> List.filter (\paragraph -> not (List.isEmpty paragraph))


{-| Each item done in turn, or the first reason one could not be.
-}
each : (a -> Result String b) -> List a -> Result String (List b)
each f items =
    List.foldr (\item rest -> Result.map2 (::) (f item) rest) (Ok []) items

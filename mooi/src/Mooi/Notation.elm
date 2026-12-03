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


{-| How a pattern is read: the parser's own way, lent to this module, as a
notation's right side is a pattern.
-}
type alias ReadPattern =
    List Token -> Result String ( Pat, List Token )


{-| The tokens of a file with its notations taken out and every ⟦ … ⟧
replaced by what it stands for.
-}
expand : ReadPattern -> List Token -> Result String (List Token)
expand readPattern tokens =
    let
        ( declarations, definitions ) =
            List.partition declares (paragraphs tokens)
    in
    traverse (notation readPattern) declarations
        |> Result.andThen (\notations -> traverse (spelledOut notations) definitions)
        |> Result.map (joinedBy Paragraph)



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


{-| The notation a paragraph declares. Its places are the names that its
right side binds.
-}
notation : ReadPattern -> List Token -> Result String Notation
notation readPattern paragraph =
    case paragraph of
        (Quote written) :: (Sym "=") :: rightSide ->
            case readPattern rightSide of
                Ok ( stands, [] ) ->
                    Ok { words = words written, places = namesIn stands, stands = stands }

                Ok ( _, extra :: _ ) ->
                    Err ("mooi: " ++ bracketed written ++ " stands for one pattern, and " ++ Lex.show extra ++ " comes after it")

                Err why ->
                    Err why

        _ ->
            Err "mooi: a notation is ⟦ … ⟧ = what it stands for"


{-| What is between the brackets, word by word: a name or a number is a
word, and so is every other mark by itself.
-}
words : String -> List String
words written =
    String.toList written
        |> List.map setApart
        |> String.concat
        |> String.split " "
        |> List.filter (\word -> word /= "")


{-| A character with spaces put round it, unless it is part of a name or a
number.
-}
setApart : Char -> String
setApart c =
    if c == ' ' || c == '\n' || c == '\t' then
        " "

    else if Char.isAlphaNum c || c == '_' then
        String.fromChar c

    else
        " " ++ String.fromChar c ++ " "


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
    traverse (spelled notations) paragraph
        |> Result.map List.concat


spelled : List Notation -> Token -> Result String (List Token)
spelled notations token =
    case token of
        Quote written ->
            meant notations written

        _ ->
            Ok [ token ]


{-| A notation that what was written has the shape of, and what was put in
each of its places.
-}
type alias Fit =
    { notation : Notation
    , letters : Dict String Token
    }


{-| What a ⟦ … ⟧ stands for, as tokens. A notation written with the same
letters is the one meant. Failing that, the one notation of the same shape
is, with the letters used here in its places.
-}
meant : List Notation -> String -> Result String (List Token)
meant notations written =
    let
        used =
            words written

        sameLetters =
            List.filter (\candidate -> candidate.words == used) notations

        sameShape =
            List.filterMap (\candidate -> Maybe.map (Fit candidate) (lettersFor candidate used)) notations
    in
    case ( sameLetters, sameShape ) of
        ( exact :: _, _ ) ->
            Ok (tokensOf Dict.empty exact.stands)

        ( [], [ only ] ) ->
            Ok (tokensOf only.letters only.notation.stands)

        ( [], [] ) ->
            Err ("mooi: nothing has said what " ++ bracketed written ++ " stands for")

        ( [], several ) ->
            Err
                ("mooi: "
                    ++ bracketed written
                    ++ " could be any of "
                    ++ String.join ", " (List.map (\fit -> bracketed (String.join " " fit.notation.words)) several)
                    ++ "; write it with the letters of the one meant"
                )


bracketed : String -> String
bracketed written =
    "⟦ " ++ written ++ " ⟧"


{-| If what is used has a notation's shape, what is put in each of its
places (a letter, or a number).
-}
lettersFor : Notation -> List String -> Maybe (Dict String Token)
lettersFor candidate used =
    fitWords candidate.places candidate.words used Dict.empty


{-| The words of a notation against the words used, one for one.
-}
fitWords : List String -> List String -> List String -> Dict String Token -> Maybe (Dict String Token)
fitWords places declared used letters =
    case ( declared, used ) of
        ( [], [] ) ->
            Just letters

        ( word :: laterDeclared, usedWord :: laterUsed ) ->
            fitWord places word usedWord letters
                |> Maybe.andThen (fitWords places laterDeclared laterUsed)

        _ ->
            Nothing


{-| A place takes the name or number put in it; any other word must be
itself.
-}
fitWord : List String -> String -> String -> Dict String Token -> Maybe (Dict String Token)
fitWord places word usedWord letters =
    if List.member word places then
        placed usedWord |> Maybe.andThen (\token -> put word token letters)

    else if word == usedWord then
        Just letters

    else
        Nothing


{-| A place must be given the same thing each time it comes.
-}
put : String -> Token -> Dict String Token -> Maybe (Dict String Token)
put place token letters =
    case Dict.get place letters of
        Nothing ->
            Just (Dict.insert place token letters)

        Just before ->
            if before == token then
                Just letters

            else
                Nothing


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
    in
    case pat of
        PVar written ->
            [ name written ]

        PAs written inner ->
            name written :: Sym "@" :: tokensOf letters inner

        PNode kind fields ->
            NodeOpen kind
                :: joinedBy (Sym ",") (List.map (\( field, inner ) -> Name field :: Sym ":" :: tokensOf letters inner) fields)
                ++ [ Sym "}" ]

        PList items Nothing ->
            Sym "[" :: joinedBy (Sym ",") (List.map (tokensOf letters) items) ++ [ Sym "]" ]

        PList items (Just others) ->
            Sym "["
                :: joinedBy (Sym ",") (List.map (tokensOf letters) items ++ [ [ Sym "...", name others ] ])
                ++ [ Sym "]" ]

        PWild ->
            [ Name "_" ]

        PLit lit ->
            [ literalToken lit ]


literalToken : Lit -> Token
literalToken lit =
    case lit of
        LNull ->
            Name "null"

        LBool True ->
            Name "true"

        LBool False ->
            Name "false"

        LNum n ->
            Number n

        LStr text ->
            Text text



-- HELPERS


{-| The tokens of a file, a definition at a time.
-}
paragraphs : List Token -> List (List Token)
paragraphs tokens =
    List.foldr
        (\token found ->
            case ( token, found ) of
                ( Paragraph, _ ) ->
                    [] :: found

                ( _, current :: rest ) ->
                    (token :: current) :: rest

                ( _, [] ) ->
                    [ [ token ] ]
        )
        [ [] ]
        tokens
        |> List.filter (\paragraph -> not (List.isEmpty paragraph))


{-| Groups of tokens as one run, with a token between each two.
-}
joinedBy : Token -> List (List Token) -> List Token
joinedBy separator groups =
    List.concat (List.intersperse [ separator ] groups)


{-| Each item done in turn, or the first reason one could not be.
-}
traverse : (a -> Result String b) -> List a -> Result String (List b)
traverse f items =
    List.foldr (\item rest -> Result.map2 (::) (f item) rest) (Ok []) items

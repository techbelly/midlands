module Mooi.Notation exposing (expand)

{-| Notations: the language being defined, written its own way.

A set of equations about a language is easier to read when the language is
on the page. So a file may say, as a textbook does, which letters it will
use for the pieces of that language and what kind of piece each stands for,

    a, b, e ∈ Expression
    op ∈ Operator
    x ∈ Name

and how it will write the language's constructs with them,

    ⟦ a op b ⟧ = binOp{op: op, left: a, right: b}
    ⟦ x = e ⟧  = decl{name: x, type: null, value: e}

and from then on use the left side wherever the right could stand, in a
pattern or in an expression:

    expr ⟦ a op b ⟧ ρ = apply op [expr a ρ, expr b ρ]

Between the brackets a letter the file has declared is a place for a piece
of its kind, and everything else (`=`, `>>`, `if`) is itself. A use may put
any letter of the same kind in a place (`⟦ e op a ⟧`, or `⟦ e1 op e2 ⟧`: a
letter with a number after it is that letter again), or a number. Which
notation is meant is told by the kinds: `⟦ n ⟧` for a number and `⟦ x ⟧` for
a name are different because `n` and `x` are.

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


{-| The tokens of a file with its letters and notations taken out and every
⟦ … ⟧ replaced by what it stands for.
-}
expand : ReadPattern -> List Token -> Result String (List Token)
expand readPattern tokens =
    let
        written =
            paragraphs tokens

        definitions =
            List.filter (\paragraph -> not (declaresLetters paragraph || declaresNotation paragraph)) written
    in
    legend readPattern written
        |> Result.andThen (\known -> traverse (spelledOut known) definitions)
        |> Result.map (joinedBy Paragraph)



-- THE LEGEND


{-| What a file says of how it writes its language: its letters, each with
its kind, and its notations.
-}
type alias Legend =
    { letters : Dict String String
    , notations : List Notation
    }


legend : ReadPattern -> List (List Token) -> Result String Legend
legend readPattern written =
    let
        withNotations letters =
            traverse (notation readPattern letters) (List.filter declaresNotation written)
                |> Result.map (Legend letters)
    in
    traverse lettersDeclared (List.filter declaresLetters written)
        |> Result.map (\declared -> Dict.fromList (List.concat declared))
        |> Result.andThen withNotations


{-| `a, b ∈ Kind` declares letters. Nothing else in mooi has a ∈ in it.
-}
declaresLetters : List Token -> Bool
declaresLetters paragraph =
    List.member (Sym "∈") paragraph


{-| The letters a paragraph declares, each with the kind it gives them.
-}
lettersDeclared : List Token -> Result String (List ( String, String ))
lettersDeclared paragraph =
    case List.reverse paragraph of
        (Name kind) :: (Sym "∈") :: lettersLastFirst ->
            List.filter (\token -> token /= Sym ",") lettersLastFirst
                |> traverse letter
                |> Result.map (List.map (\written -> ( written, kind )))

        _ ->
            Err "mooi: letters are declared as `a, b ∈ Kind`"


letter : Token -> Result String String
letter token =
    case token of
        Name written ->
            Ok written

        _ ->
            Err ("mooi: " ++ Lex.show token ++ " cannot be a letter; letters are declared as `a, b ∈ Kind`")


{-| The kind of piece a word is a place for, if it is one of the file's
letters: the letter itself, or the letter with a number after it.
-}
kindOf : Dict String String -> String -> Maybe String
kindOf letters word =
    Dict.get (withoutNumber word) letters


withoutNumber : String -> String
withoutNumber word =
    case String.uncons (String.reverse word) of
        Just ( last, before ) ->
            if Char.isDigit last && before /= "" then
                withoutNumber (String.reverse before)

            else
                word

        Nothing ->
            word



-- NOTATIONS


{-| One way of writing: its words as written, and what it stands for.
-}
type alias Notation =
    { words : List String
    , stands : Pat
    }


{-| A definition that starts `⟦ … ⟧ =` declares a notation.
-}
declaresNotation : List Token -> Bool
declaresNotation paragraph =
    case paragraph of
        (Quote _) :: (Sym "=") :: _ ->
            True

        _ ->
            False


{-| The notation a paragraph declares. Every name on its right side must be
one of its places, or there would be nothing to put there.
-}
notation : ReadPattern -> Dict String String -> List Token -> Result String Notation
notation readPattern letters paragraph =
    case paragraph of
        (Quote written) :: (Sym "=") :: rightSide ->
            case readPattern rightSide of
                Ok ( stands, [] ) ->
                    placesNamed letters written stands
                        |> Result.map (\_ -> { words = words written, stands = stands })

                Ok ( _, extra :: _ ) ->
                    Err ("mooi: " ++ bracketed written ++ " stands for one pattern, and " ++ Lex.show extra ++ " comes after it")

                Err why ->
                    Err why

        _ ->
            Err "mooi: a notation is ⟦ … ⟧ = what it stands for"


placesNamed : Dict String String -> String -> Pat -> Result String ()
placesNamed letters written stands =
    let
        places =
            List.filter (\word -> kindOf letters word /= Nothing) (words written)
    in
    case List.filter (\name -> not (List.member name places)) (namesIn stands) of
        [] ->
            Ok ()

        stray :: _ ->
            Err
                ("mooi: "
                    ++ bracketed written
                    ++ " is said to stand for something with '"
                    ++ stray
                    ++ "' in it, which is not a letter between the brackets (letters are declared as `"
                    ++ stray
                    ++ " ∈ Kind`)"
                )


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
spelledOut : Legend -> List Token -> Result String (List Token)
spelledOut known paragraph =
    traverse (spelled known) paragraph
        |> Result.map List.concat


spelled : Legend -> Token -> Result String (List Token)
spelled known token =
    case token of
        Quote written ->
            meant known written

        _ ->
            Ok [ token ]


{-| A notation that what was written fits, and what was put in each of its
places.
-}
type alias Fit =
    { notation : Notation
    , put : Dict String Token
    }


{-| What a ⟦ … ⟧ stands for, as tokens: the one notation it fits, with what
was written in its places.
-}
meant : Legend -> String -> Result String (List Token)
meant known written =
    let
        used =
            words written

        fit candidate =
            Maybe.map (Fit candidate) (fitWords known.letters candidate.words used Dict.empty)
    in
    case List.filterMap fit known.notations of
        [ only ] ->
            Ok (tokensOf only.put only.notation.stands)

        [] ->
            Err ("mooi: nothing has said what " ++ bracketed written ++ " stands for" ++ strangers known used)

        several ->
            Err
                ("mooi: "
                    ++ bracketed written
                    ++ " could be any of "
                    ++ String.join ", " (List.map (\each -> bracketed (String.join " " each.notation.words)) several)
                )


{-| The names used that are neither letters of the file nor words of any
notation, as the likeliest reason nothing fits: a letter not declared.
-}
strangers : Legend -> List String -> String
strangers known used =
    let
        isName word =
            String.any Char.isAlpha (String.left 1 word)

        isKnown word =
            kindOf known.letters word /= Nothing || List.any (\each -> List.member word each.words) known.notations
    in
    case List.filter (\word -> isName word && not (isKnown word)) used of
        [] ->
            ""

        unknown ->
            " (" ++ String.join ", " (List.map (\word -> "'" ++ word ++ "'") unknown) ++ " is no letter of this file: letters are declared as `a, b ∈ Kind`)"


bracketed : String -> String
bracketed written =
    "⟦ " ++ written ++ " ⟧"


{-| The words of a notation against the words used, one for one, and what
was put in each place.
-}
fitWords : Dict String String -> List String -> List String -> Dict String Token -> Maybe (Dict String Token)
fitWords letters declared used soFar =
    case ( declared, used ) of
        ( [], [] ) ->
            Just soFar

        ( word :: laterDeclared, usedWord :: laterUsed ) ->
            fitWord letters word usedWord soFar
                |> Maybe.andThen (fitWords letters laterDeclared laterUsed)

        _ ->
            Nothing


{-| A place takes a letter of its own kind, or a number; any other word
must be itself.
-}
fitWord : Dict String String -> String -> String -> Dict String Token -> Maybe (Dict String Token)
fitWord letters word usedWord soFar =
    case kindOf letters word of
        Nothing ->
            if word == usedWord then
                Just soFar

            else
                Nothing

        Just kind ->
            if kindOf letters usedWord == Just kind then
                put word (Name usedWord) soFar

            else
                Maybe.andThen (\number -> put word (Number number) soFar) (String.toFloat usedWord)


{-| A place must be given the same thing each time it comes.
-}
put : String -> Token -> Dict String Token -> Maybe (Dict String Token)
put place token soFar =
    case Dict.get place soFar of
        Nothing ->
            Just (Dict.insert place token soFar)

        Just before ->
            if before == token then
                Just soFar

            else
                Nothing


{-| A pattern written out as tokens again, with other letters for its names
where some are given. What it writes can be read as a pattern or as an
expression: a node, a list, a name and a literal are written the same way
in both.
-}
tokensOf : Dict String Token -> Pat -> List Token
tokensOf placed pat =
    let
        name written =
            Maybe.withDefault (Name written) (Dict.get written placed)
    in
    case pat of
        PVar written ->
            [ name written ]

        PAs written inner ->
            name written :: Sym "@" :: tokensOf placed inner

        PNode kind fields ->
            NodeOpen kind
                :: joinedBy (Sym ",") (List.map (\( field, inner ) -> Name field :: Sym ":" :: tokensOf placed inner) fields)
                ++ [ Sym "}" ]

        PList items Nothing ->
            Sym "[" :: joinedBy (Sym ",") (List.map (tokensOf placed) items) ++ [ Sym "]" ]

        PList items (Just others) ->
            Sym "["
                :: joinedBy (Sym ",") (List.map (tokensOf placed) items ++ [ [ Sym "...", name others ] ])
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

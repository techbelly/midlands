module Mooi.Notation exposing (Notation, expand)

{-| Notations: the language being defined, written its own way.

A set of equations about a language is easier to read when the language is
on the page. So a file may say, as a textbook does, which letters it will
use for the pieces of that language and what kind of piece each stands for,

    a, b, e ∈ Expression
    op ∈ Operator
    x ∈ Name

and how it will write the language's constructs with them, laid out as a
grammar is, each kind of piece over the ways of writing one,

    Expression ::=
      ⟦ a op b ⟧ = binOp{op: op, left: a, right: b}
      ⟦ x ⟧      = var{name: x}

and from then on use the left side wherever the right could stand, in a
pattern or in an expression:

    expr ⟦ a op b ⟧ ρ = apply op [expr a ρ, expr b ρ]

Between the brackets a letter the file has declared is a place for a piece
of its kind, and everything else (`=`, `>>`, `if`) is itself. A use may put
any letter of the same kind in a place (`⟦ e op a ⟧`, or `⟦ e1 op e2 ⟧`: a
letter with a number after it is that letter again), or a number. Which
notation is meant is told by the kinds: `⟦ n ⟧` for a number and `⟦ x ⟧` for
a name are different because `n` and `x` are.

The kinds are names and no more: they tell a place from a literal word and
one notation from another, and nothing checks that what a place is given
when the equations run is of its kind.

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
⟦ … ⟧ replaced by what it stands for, and beside them the notations the
file declared.
-}
expand : ReadPattern -> List Token -> Result String { notations : List Notation, tokens : List Token }
expand readPattern tokens =
    let
        written =
            paragraphs tokens

        definitions =
            List.filter (\paragraph -> not (declaresLetters paragraph || declaresNotations paragraph)) written

        spelledWith known =
            traverse (spelledOut known) definitions
                |> Result.map (\spelled_ -> { notations = known.notations, tokens = joinedBy Paragraph spelled_ })
    in
    Result.andThen spelledWith (legend readPattern written)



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
            traverse (notationsDeclared readPattern letters) (List.filter declaresNotations written)
                |> Result.map (\declared -> Legend letters (List.concat declared))
    in
    traverse lettersDeclared (List.filter declaresLetters written)
        |> Result.map (\declared -> Dict.fromList (List.concat declared))
        |> Result.andThen withNotations


{-| `a, b ∈ Kind` declares letters, and `as ∈ Kind*` a letter for several
of a kind. Nothing else in mooi has a ∈ in it.
-}
declaresLetters : List Token -> Bool
declaresLetters paragraph =
    List.member (Sym "∈") paragraph


{-| The letters a paragraph declares, each with the kind it gives them.
-}
lettersDeclared : List Token -> Result String (List ( String, String ))
lettersDeclared paragraph =
    let
        ofKind kind lettersLastFirst =
            List.filter (\token -> token /= Sym ",") lettersLastFirst
                |> traverse letter
                |> Result.map (List.map (\written -> ( written, kind )))
    in
    case List.reverse paragraph of
        (Name kind) :: (Sym "∈") :: lettersLastFirst ->
            ofKind kind lettersLastFirst

        (Sym "*") :: (Name kind) :: (Sym "∈") :: lettersLastFirst ->
            ofKind (kind ++ "*") lettersLastFirst

        _ ->
            Err "mooi: letters are declared as `a, b ∈ Kind`, or `as ∈ Kind*` for several of a kind"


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


{-| One way of writing a kind of piece: as it was written, its words, and
what it stands for.
-}
type alias Notation =
    { kind : String
    , written : String
    , words : List String
    , stands : Pat
    }


{-| `Kind ::=` at the margin, with notations under it, declares them.
-}
declaresNotations : List Token -> Bool
declaresNotations paragraph =
    case paragraph of
        (Name _) :: (Sym ":") :: (Sym ":") :: (Sym "=") :: _ ->
            True

        _ ->
            False


{-| The notations a paragraph declares, all of the kind at its head.
-}
notationsDeclared : ReadPattern -> Dict String String -> List Token -> Result String (List Notation)
notationsDeclared readPattern letters paragraph =
    case paragraph of
        (Name kind) :: (Sym ":") :: (Sym ":") :: (Sym "=") :: under ->
            notations readPattern letters kind under

        _ ->
            Err "mooi: notations are declared under `Kind ::=`"


{-| Each `⟦ … ⟧ = what it stands for` in turn, to the end of the paragraph.
-}
notations : ReadPattern -> Dict String String -> String -> List Token -> Result String (List Notation)
notations readPattern letters kind tokens =
    case tokens of
        [] ->
            Ok []

        (Quote written) :: (Sym "=") :: rightSide ->
            let
                declared ( stands, later ) =
                    Result.map2 (\_ others -> { kind = kind, written = String.join " " (String.words written), words = words written, stands = stands } :: others)
                        (placesNamed letters written stands)
                        (notations readPattern letters kind later)
            in
            Result.andThen declared (readPattern rightSide)

        stray :: _ ->
            Err ("mooi: under `" ++ kind ++ " ::=` each line is ⟦ … ⟧ = what it stands for, and " ++ Lex.show stray ++ " is not")


{-| A notation's places and the names on its right side must be the same:
a name with no place has nothing to be given, and a place with no name is
never looked at.
-}
placesNamed : Dict String String -> String -> Pat -> Result String ()
placesNamed letters written stands =
    let
        places =
            List.filter (\word -> kindOf letters word /= Nothing) (words written)

        names =
            namesIn stands

        withoutPlace =
            List.filter (\name -> not (List.member name places)) names

        withoutName =
            List.filter (\place -> not (List.member place names)) places
    in
    case ( withoutPlace, withoutName ) of
        ( [], [] ) ->
            Ok ()

        ( [], unused :: _ ) ->
            Err ("mooi: " ++ bracketed written ++ " has '" ++ unused ++ "' between its brackets, and what it stands for has no '" ++ unused ++ "' in it")

        ( stray :: _, _ ) ->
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
                    ++ String.join ", " (List.map (\each -> "the " ++ each.notation.kind ++ " " ++ bracketed (String.join " " each.notation.words)) several)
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

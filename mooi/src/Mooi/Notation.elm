module Mooi.Notation exposing (Notation, expand)

import Dict exposing (Dict)
import Mooi.Lex as Lex exposing (Token(..))
import Mooi.Syntax exposing (Lit(..), Pat(..))


{-| How a pattern is read: the parser's own way, lent to this module.
-}
type alias ReadPattern =
    List Token -> Result String ( Pat, List Token )


{-| The tokens with every ⟦ … ⟧ replaced by what it stands for, and the notations declared.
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


{-| How a file writes its language: its letters, each with its kind, and its notations.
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


declaresLetters : List Token -> Bool
declaresLetters paragraph =
    List.member (Sym "∈") paragraph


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


{-| The kind of piece a word is a place for, if it is one of the file's letters (`a`, or `a1`).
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


{-| One way of writing a kind of piece: as it was written, its words, and what it stands for.
-}
type alias Notation =
    { kind : String
    , written : String
    , words : List String
    , stands : Pat
    }


declaresNotations : List Token -> Bool
declaresNotations paragraph =
    case paragraph of
        (Name _) :: (Sym ":") :: (Sym ":") :: (Sym "=") :: _ ->
            True

        _ ->
            False


notationsDeclared : ReadPattern -> Dict String String -> List Token -> Result String (List Notation)
notationsDeclared readPattern letters paragraph =
    case paragraph of
        (Name kind) :: (Sym ":") :: (Sym ":") :: (Sym "=") :: under ->
            notations readPattern letters kind under

        _ ->
            Err "mooi: notations are declared under `Kind ::=`"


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


{-| A notation's places and the names on its right side must be the same.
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


{-| What is between the brackets, word by word: a name or a number, or any other mark by itself.
-}
words : String -> List String
words written =
    String.toList written
        |> List.map setApart
        |> String.concat
        |> String.split " "
        |> List.filter (\word -> word /= "")


setApart : Char -> String
setApart c =
    if c == ' ' || c == '\n' || c == '\t' then
        " "

    else if Char.isAlphaNum c || c == '_' then
        String.fromChar c

    else
        " " ++ String.fromChar c ++ " "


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


{-| A notation that what was written fits, and what was put in each of its places.
-}
type alias Fit =
    { notation : Notation
    , put : Dict String Token
    }


{-| What a ⟦ … ⟧ stands for, as tokens: the one notation it fits, with what was put in its places.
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


{-| A complaint of the names used that are neither letters of the file nor words of any notation.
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


{-| The words of a notation against the words used, one for one, and what was put in each place.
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


{-| A pattern written out as tokens again, with other letters for its names where some are given.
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


joinedBy : Token -> List (List Token) -> List Token
joinedBy separator groups =
    List.concat (List.intersperse [ separator ] groups)


traverse : (a -> Result String b) -> List a -> Result String (List b)
traverse f items =
    List.foldr (\item rest -> Result.map2 (::) (f item) rest) (Ok []) items

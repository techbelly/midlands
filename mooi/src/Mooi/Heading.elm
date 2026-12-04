module Mooi.Heading exposing (kept)

{-| What a heading says of its name, held to.

    expr (ρ : Environment) : Expression → Value

says that `expr` takes ρ and then an Expression. Two things are checked of
the equations under it. They take as many arguments as the heading says.
And if the text sets out the ways of writing an Expression (under
`Expression ::=`), there is an equation for each of them: one whose pattern
in that place fits whatever is written that way.

A kind the text sets out no ways of writing for is not checked: it is for
the reader. But a kind that is nearly the name of one the text does set
out, `Expresion`, is taken for that name mistyped and refused, since
otherwise the mistake would only mean that nothing was checked.

-}

import Dict exposing (Dict)
import Mooi.Notation exposing (Notation)
import Mooi.Syntax exposing (Clause, Pat(..))


type alias Heading =
    { name : String
    , parameters : Int
    , kinds : List String
    }


{-| The clauses, if those of each name that has a heading are as the
heading says, or the first thing that is not.
-}
kept : List Heading -> List Notation -> Dict String (List Clause) -> Result String (Dict String (List Clause))
kept headings notations clauses =
    case List.filterMap (broken notations clauses) headings of
        why :: _ ->
            Err why

        [] ->
            Ok clauses


broken : List Notation -> Dict String (List Clause) -> Heading -> Maybe String
broken notations clauses heading =
    case Dict.get heading.name clauses of
        Just ofTheName ->
            firstOf [ miscounted heading ofTheName, mistyped notations heading, uncovered notations heading ofTheName ]

        Nothing ->
            Nothing


firstOf : List (Maybe a) -> Maybe a
firstOf maybes =
    List.head (List.filterMap identity maybes)



-- THE COUNT


miscounted : Heading -> List Clause -> Maybe String
miscounted heading clauses =
    let
        said =
            heading.parameters + List.length heading.kinds

        taken =
            Maybe.withDefault 0 (Maybe.map (\clause -> List.length clause.pats) (List.head clauses))
    in
    if taken == said then
        Nothing

    else
        Just
            ("mooi: the heading of '"
                ++ heading.name
                ++ "' says it takes "
                ++ String.fromInt said
                ++ ", and its clauses take "
                ++ String.fromInt taken
            )



-- A KIND MISTYPED


{-| A kind of the heading's that the text sets out nothing for, and that
is a letter or two away from one it does. Only long names are held to
this (State and Stage are both good names), and a plural is let be
(`Statements` beside `Statement`).
-}
mistyped : List Notation -> Heading -> Maybe String
mistyped notations heading =
    let
        setOut =
            List.map .kind notations

        near kind known =
            (String.length known >= 7)
                && (kind /= known ++ "s")
                && (distance (String.toList kind) (String.toList known) <= 2)

        meant kind =
            if List.member kind setOut then
                Nothing

            else
                List.filter (near kind) setOut
                    |> List.head
                    |> Maybe.map
                        (\known ->
                            "mooi: the heading of '"
                                ++ heading.name
                                ++ "' says "
                                ++ kind
                                ++ ", and the kind set out here is "
                                ++ known
                        )
    in
    firstOf (List.map meant heading.kinds)


{-| How many letters must be put in, taken out or changed to make one word
of another.
-}
distance : List Char -> List Char -> Int
distance from to =
    let
        -- one row of the table for each letter of `from`: how far each start of `to` is from the letters so far
        row letter above =
            List.map3 (cheapest letter) to above (List.drop 1 above)
                |> List.foldl (\choose soFar -> soFar ++ [ choose (lastOr 0 soFar) ]) [ lastOr 0 (List.take 1 above) + 1 ]

        cheapest letter other diagonal up left =
            min (min (up + 1) (left + 1))
                (diagonal
                    + (if letter == other then
                        0

                       else
                        1
                      )
                )
    in
    List.foldl row (List.range 0 (List.length to)) from |> lastOr 0


lastOr : a -> List a -> a
lastOr otherwise items =
    List.head (List.reverse items) |> Maybe.withDefault otherwise



-- EVERY WAY OF WRITING


{-| The first way of writing one of the heading's kinds that no equation
is for.
-}
uncovered : List Notation -> Heading -> List Clause -> Maybe String
uncovered notations heading clauses =
    List.indexedMap (uncoveredAt notations heading clauses) heading.kinds
        |> firstOf


uncoveredAt : List Notation -> Heading -> List Clause -> Int -> String -> Maybe String
uncoveredAt notations heading clauses place kind =
    let
        written =
            List.filterMap (\clause -> List.head (List.drop (heading.parameters + place) clause.pats)) clauses

        left notation =
            notation.kind == kind && not (List.any (\pattern -> fitsAll pattern notation.stands) written)
    in
    List.filter left notations
        |> List.head
        |> Maybe.map (\notation -> "mooi: '" ++ heading.name ++ "' has no equation for ⟦ " ++ notation.written ++ " ⟧")


{-| Whether a pattern fits everything a way of writing can stand for. What
the way of writing stands for is a pattern too, with a name where a piece
goes, and a name there may be anything.
-}
fitsAll : Pat -> Pat -> Bool
fitsAll pattern stands =
    case ( pattern, stands ) of
        ( PWild, _ ) ->
            True

        ( PVar _, _ ) ->
            True

        ( PAs _ inner, _ ) ->
            fitsAll inner stands

        ( _, PAs _ inner ) ->
            fitsAll pattern inner

        ( PLit literal, PLit stood ) ->
            literal == stood

        ( PNode kind fields, PNode stoodKind stoodFields ) ->
            kind == stoodKind && List.all (fieldFitsAll stoodFields) fields

        ( PList items rest, PList stoodItems stoodRest ) ->
            listFitsAll items rest stoodItems stoodRest

        _ ->
            False


{-| A field the way of writing says nothing of may hold anything.
-}
fieldFitsAll : List ( String, Pat ) -> ( String, Pat ) -> Bool
fieldFitsAll stoodFields ( name, pattern ) =
    case List.filter (\( stoodName, _ ) -> stoodName == name) stoodFields of
        ( _, stood ) :: _ ->
            fitsAll pattern stood

        [] ->
            fitsAll pattern PWild


listFitsAll : List Pat -> Maybe String -> List Pat -> Maybe String -> Bool
listFitsAll items rest stoodItems stoodRest =
    let
        itemsFit =
            List.all identity (List.map2 fitsAll items stoodItems)
    in
    case rest of
        Just _ ->
            List.length stoodItems >= List.length items && itemsFit

        Nothing ->
            stoodRest == Nothing && List.length stoodItems == List.length items && itemsFit

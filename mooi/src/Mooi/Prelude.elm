module Mooi.Prelude exposing (prelude)

{-| The prelude: plain list functions, curried by arity like every mooi
function. Hosts add their own primitives beside these. `fail` refuses the
program with a message; `must x msg` is x, or that refusal when x is
missing.
-}

import Dict exposing (Dict)
import Mooi exposing (M, Value(..), andThen, apply, broken, call, fn1, fn2, fn3, isNull, map, pure1, refuse, same, succeed, toStr, traverse, truthy)


prelude : Dict String (Value s)
prelude =
    Dict.fromList
        [ ( "fail", fn1 (\message -> refuse (toStr message)) )
        , ( "otherwise", Bool True )
        , ( "must", fn2 must )
        , ( "fmt", fn2 (\text items -> list items |> map (\values -> Str (fmt (toStr text) values))) )
        , ( "not", pure1 (\value -> Bool (not (truthy value))) )
        , ( "id", pure1 identity )
        , ( "str", pure1 (\value -> Str (toStr value)) )
        , ( "map", fn2 (\function items -> list items |> andThen (traverse (apply function)) |> map List) )
        , ( "mapi", fn2 (\function items -> list items |> andThen (indexed function) |> map List) )
        , ( "each", fn2 (\function items -> list items |> andThen (traverse (apply function)) |> map (always Null)) )
        , ( "eachi", fn2 (\function items -> list items |> andThen (indexed function) |> map (always Null)) )
        , ( "filter", fn2 (\test items -> list items |> andThen (keeping test) |> map List) )
        , ( "find", fn2 (\test items -> list items |> andThen (firstWhere test) |> map (Maybe.withDefault Null)) )
        , ( "all", fn2 (\test items -> list items |> andThen (allWhere test) |> map Bool) )
        , ( "any", fn2 (\test items -> list items |> andThen (anyWhere test) |> map Bool) )
        , ( "foldl", fn3 (\function start items -> list items |> andThen (foldLeft function start)) )
        , ( "foldr", fn3 (\function start items -> list items |> andThen (foldRight function start)) )
        , ( "zipWith", fn3 zipWith )
        , ( "zip", fn2 (\these those -> zipped these those |> map (\pairs -> List (List.map List pairs))) )
        , ( "replicate", fn2 (\times value -> count times |> map (\howMany -> List (List.repeat howMany value))) )
        , ( "compact", onList (\values -> List (List.filter (\value -> not (isNull value)) values)) )
        , ( "indices", onList (\values -> List (List.indexedMap (\index _ -> int index) values)) )
        , ( "reverse", onList (\values -> List (List.reverse values)) )
        , ( "concat", onList flattened )
        , ( "concatMap", fn2 (\function items -> list items |> andThen (traverse (apply function)) |> map flattened) )
        , ( "length", onList (\values -> int (List.length values)) )
        , ( "head", onList (\values -> Maybe.withDefault Null (List.head values)) )
        , ( "at", fn2 (\items index -> map2 itemAt (list items) (count index)) )
        , ( "take", fn2 (\howMany items -> map2 List.take (count howMany) (list items) |> map List) )
        , ( "drop", fn2 (\howMany items -> map2 List.drop (count howMany) (list items) |> map List) )
        , ( "sum", fn1 (\items -> list items |> andThen (traverse number) |> map (\numbers -> Num (List.sum numbers))) )
        , ( "range", fn1 (\end -> count end |> map (\howMany -> List (List.map int (List.range 0 (howMany - 1))))) )
        , ( "member", fn2 (\value items -> list items |> map (\values -> Bool (List.any (same value) values))) )
        , ( "indexOf", fn2 (\value items -> list items |> map (indexOf value)) )
        ]


{-| A function of one list, with no more to it than its answer.
-}
onList : (List (Value s) -> Value s) -> Value s
onList function =
    fn1 (\items -> list items |> map function)


must : Value s -> Value s -> M s (Value s)
must value message =
    if isNull value then
        refuse (toStr message)

    else
        succeed value


{-| What is at a place in a list, counting from 0, or the missing value if
the list does not reach so far.
-}
itemAt : List (Value s) -> Int -> Value s
itemAt values index =
    Maybe.withDefault Null (List.head (List.drop index values))


{-| Where in a list a value first is, or the missing value if it is not
there.
-}
indexOf : Value s -> List (Value s) -> Value s
indexOf value values =
    case List.filter (\( _, item ) -> same value item) (List.indexedMap Tuple.pair values) of
        ( index, _ ) :: _ ->
            int index

        [] ->
            Null


map2 : (a -> b -> c) -> M s a -> M s b -> M s c
map2 function first second =
    first |> andThen (\value -> second |> map (function value))


int : Int -> Value s
int whole =
    Num (toFloat whole)


list : Value s -> M s (List (Value s))
list value =
    case value of
        List values ->
            succeed values

        _ ->
            broken ("a list was wanted, not " ++ Mooi.describe value)


number : Value s -> M s Float
number value =
    case value of
        Num float ->
            succeed float

        _ ->
            broken ("a number was wanted, not " ++ Mooi.describe value)


{-| A whole number: mooi's numbers are all floats, and one that counts
things or says where in a list is rounded.
-}
count : Value s -> M s Int
count value =
    number value |> map round


{-| `foldl f start [a, b]` is `f (f start a) b`.
-}
foldLeft : Value s -> Value s -> List (Value s) -> M s (Value s)
foldLeft function start values =
    Mooi.fold (\soFar value -> call function [ soFar, value ]) start values


{-| `foldr f start [a, b]` is `f a (f b start)`.
-}
foldRight : Value s -> Value s -> List (Value s) -> M s (Value s)
foldRight function start values =
    Mooi.fold (\soFar value -> call function [ value, soFar ]) start (List.reverse values)


{-| A list of lists, flattened once: what is not a list stays as it is.
-}
flattened : List (Value s) -> Value s
flattened values =
    List (List.concatMap flat values)


flat : Value s -> List (Value s)
flat value =
    case value of
        List values ->
            values

        _ ->
            [ value ]


zipWith : Value s -> Value s -> Value s -> M s (Value s)
zipWith function these those =
    zipped these those |> andThen (traverse (call function)) |> map List


{-| Two lists, paired item by item: each pair the two arguments for a
function of two.
-}
zipped : Value s -> Value s -> M s (List (List (Value s)))
zipped these those =
    map2 paired (list these) (list those)


{-| Pairs, as far as the first list goes: where the second has run out its
part is missing.
-}
paired : List (Value s) -> List (Value s) -> List (List (Value s))
paired these those =
    case ( these, those ) of
        ( this :: laterThese, that :: laterThose ) ->
            [ this, that ] :: paired laterThese laterThose

        ( this :: laterThese, [] ) ->
            [ this, Null ] :: paired laterThese []

        ( [], _ ) ->
            []


{-| A function of an item and where it is in the list, applied to each.
-}
indexed : Value s -> List (Value s) -> M s (List (Value s))
indexed function values =
    traverse (\( index, value ) -> call function [ value, int index ]) (List.indexedMap Tuple.pair values)


keeping : Value s -> List (Value s) -> M s (List (Value s))
keeping test values =
    traverse (\value -> apply test value |> map (\passes -> ( truthy passes, value ))) values
        |> map (\marked -> List.map Tuple.second (List.filter Tuple.first marked))


negated : Value s -> Value s
negated test =
    fn1 (\value -> apply test value |> map (\passes -> Bool (not (truthy passes))))


{-| The first that passes a test, asking no further.
-}
firstWhere : Value s -> List (Value s) -> M s (Maybe (Value s))
firstWhere test values =
    case values of
        [] ->
            succeed Nothing

        value :: rest ->
            apply test value
                |> andThen
                    (\passes ->
                        if truthy passes then
                            succeed (Just value)

                        else
                            firstWhere test rest
                    )


{-| Whether any passes a test, asking no further than the first that does.
-}
anyWhere : Value s -> List (Value s) -> M s Bool
anyWhere test values =
    firstWhere test values |> map (\found -> found /= Nothing)


{-| Whether all pass a test, asking no further than the first that does not.
-}
allWhere : Value s -> List (Value s) -> M s Bool
allWhere test values =
    anyWhere (negated test) values |> map not


{-| A message: each % in the text is the next value, as text, or a ? where
the values have run out.
-}
fmt : String -> List (Value s) -> String
fmt text values =
    case String.split "%" text of
        [] ->
            ""

        first :: afterEachPercent ->
            let
                shown =
                    List.map toStr values ++ List.repeat (List.length afterEachPercent) "?"
            in
            first ++ String.concat (List.map2 (++) shown afterEachPercent)

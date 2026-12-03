module Mooi.Prelude exposing (prelude)

{-| The prelude: plain list functions, curried by arity like every mooi
function. Hosts add their own primitives beside these. `fail` refuses the
program with a message; `must x msg` is x, or that refusal when x is
missing.
-}

import Dict exposing (Dict)
import Mooi exposing (M, Value(..), andThen, apply, broken, call, fn1, fn2, fn3, isNull, map, pure1, pure2, refuse, same, succeed, toStr, traverse, truthy)


prelude : Dict String (Value s)
prelude =
    Dict.fromList
        [ ( "fail", fn1 (\message -> refuse (toStr message)) )
        , ( "otherwise", Bool True )
        , ( "must", fn2 must )
        , ( "fmt", fn2 (\text xs -> list xs |> map (\values -> Str (fmt (toStr text) values))) )
        , ( "not", pure1 (\x -> Bool (not (truthy x))) )
        , ( "id", pure1 identity )
        , ( "str", pure1 (\x -> Str (toStr x)) )
        , ( "map", fn2 (\f xs -> list xs |> andThen (traverse (apply f)) |> map List) )
        , ( "mapi", fn2 (\f xs -> list xs |> andThen (indexed f) |> map List) )
        , ( "each", fn2 (\f xs -> list xs |> andThen (traverse (apply f)) |> map (always Null)) )
        , ( "eachi", fn2 (\f xs -> list xs |> andThen (indexed f) |> map (always Null)) )
        , ( "filter", fn2 (\f xs -> list xs |> andThen (keeping f) |> map List) )
        , ( "find", fn2 (\f xs -> list xs |> andThen (firstWhere f) |> map (Maybe.withDefault Null)) )
        , ( "all", fn2 (\f xs -> list xs |> andThen (firstWhere (negated f)) |> map (\found -> Bool (found == Nothing))) )
        , ( "any", fn2 (\f xs -> list xs |> andThen (firstWhere f) |> map (\found -> Bool (found /= Nothing))) )
        , ( "foldl", fn3 (\f start xs -> list xs |> andThen (Mooi.fold (\acc x -> call f [ acc, x ]) start)) )
        , ( "foldr", fn3 (\f start xs -> list xs |> map List.reverse |> andThen (Mooi.fold (\acc x -> call f [ x, acc ]) start)) )
        , ( "zipWith", fn3 (\f a b -> zipped a b |> andThen (traverse (\( x, y ) -> call f [ x, y ])) |> map List) )
        , ( "zip", fn2 (\a b -> zipped a b |> map (\pairs -> List (List.map (\( x, y ) -> List [ x, y ]) pairs))) )
        , ( "replicate", fn2 (\n x -> count n |> map (\times -> List (List.repeat times x))) )
        , ( "compact", onList (\values -> List (List.filter (\x -> not (isNull x)) values)) )
        , ( "indices", onList (\values -> List (List.indexedMap (\i _ -> int i) values)) )
        , ( "reverse", onList (\values -> List (List.reverse values)) )
        , ( "concat", onList flattened )
        , ( "concatMap", fn2 (\f xs -> list xs |> andThen (traverse (apply f)) |> map flattened) )
        , ( "length", onList (\values -> int (List.length values)) )
        , ( "head", onList (\values -> Maybe.withDefault Null (List.head values)) )
        , ( "at", fn2 (\xs i -> map2 itemAt (list xs) (count i)) )
        , ( "take", fn2 (\n xs -> map2 (\wanted values -> List (List.take wanted values)) (count n) (list xs)) )
        , ( "drop", fn2 (\n xs -> map2 (\unwanted values -> List (List.drop unwanted values)) (count n) (list xs)) )
        , ( "sum", fn1 (\xs -> list xs |> andThen (traverse number) |> map (\numbers -> Num (List.sum numbers))) )
        , ( "range", fn1 (\n -> count n |> map (\end -> List (List.map int (List.range 0 (end - 1))))) )
        , ( "member", fn2 (\x xs -> list xs |> map (\values -> Bool (List.any (same x) values))) )
        , ( "indexOf", fn2 (\x xs -> list xs |> map (indexOf x)) )
        ]


{-| A function of one list, with no more to it than its answer.
-}
onList : (List (Value s) -> Value s) -> Value s
onList f =
    fn1 (\xs -> list xs |> map f)


must : Value s -> Value s -> M s (Value s)
must x message =
    if isNull x then
        refuse (toStr message)

    else
        succeed x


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
indexOf x values =
    case List.filter (\( _, y ) -> same x y) (List.indexedMap Tuple.pair values) of
        ( i, _ ) :: _ ->
            int i

        [] ->
            Null


map2 : (a -> b -> c) -> M s a -> M s b -> M s c
map2 f first second =
    first |> andThen (\a -> second |> map (f a))


int : Int -> Value s
int i =
    Num (toFloat i)


list : Value s -> M s (List (Value s))
list v =
    case v of
        List values ->
            succeed values

        _ ->
            broken ("a list was wanted, not " ++ Mooi.describe v)


{-| Two lists, paired item by item.
-}
zipped : Value s -> Value s -> M s (List ( Value s, Value s ))
zipped a b =
    map2 zip (list a) (list b)


number : Value s -> M s Float
number v =
    case v of
        Num n ->
            succeed n

        _ ->
            broken ("a number was wanted, not " ++ Mooi.describe v)


{-| A whole number: mooi's numbers are all floats, and one that counts
things or says where in a list is rounded.
-}
count : Value s -> M s Int
count v =
    number v |> map round


{-| A list of lists, flattened once: what is not a list stays as it is.
-}
flattened : List (Value s) -> Value s
flattened values =
    List (List.concatMap flat values)


flat : Value s -> List (Value s)
flat v =
    case v of
        List values ->
            values

        _ ->
            [ v ]


{-| Pairs, as far as the first list goes: where the second has run out its
part is missing.
-}
zip : List (Value s) -> List (Value s) -> List ( Value s, Value s )
zip xs ys =
    case ( xs, ys ) of
        ( x :: xrest, y :: yrest ) ->
            ( x, y ) :: zip xrest yrest

        ( x :: xrest, [] ) ->
            ( x, Null ) :: zip xrest []

        ( [], _ ) ->
            []


{-| A function of an item and where it is in the list, applied to each.
-}
indexed : Value s -> List (Value s) -> M s (List (Value s))
indexed f values =
    traverse (\( i, x ) -> call f [ x, int i ]) (List.indexedMap Tuple.pair values)


keeping : Value s -> List (Value s) -> M s (List (Value s))
keeping f values =
    traverse (\x -> apply f x |> map (\keep -> ( truthy keep, x ))) values
        |> map (\marked -> List.map Tuple.second (List.filter Tuple.first marked))


negated : Value s -> Value s
negated f =
    fn1 (\x -> apply f x |> map (\v -> Bool (not (truthy v))))


{-| The first that satisfies f, asking no further.
-}
firstWhere : Value s -> List (Value s) -> M s (Maybe (Value s))
firstWhere f values =
    case values of
        [] ->
            succeed Nothing

        x :: rest ->
            apply f x
                |> andThen
                    (\v ->
                        if truthy v then
                            succeed (Just x)

                        else
                            firstWhere f rest
                    )


{-| A message: each % in the text is the next value, as text.
-}
fmt : String -> List (Value s) -> String
fmt text values =
    case String.split "%" text of
        [] ->
            ""

        first :: rest ->
            first ++ String.concat (List.map2 (\piece v -> v ++ piece) rest (List.map toStr values ++ List.repeat (List.length rest) "?"))

module Mooi.Prelude exposing (prelude)

{-| The prelude: plain list functions, curried by arity like every Mooi
function. Hosts add their own primitives beside these. `fail` refuses the
program with a message; `must x msg` is x, or that refusal when x is
missing.
-}

import Dict exposing (Dict)
import Mooi exposing (M, Value(..), andThen, apply, broken, fn1, fn2, fn3, isNull, map, pure1, pure2, refuse, same, succeed, toStr, traverse, truthy)


prelude : Dict String (Value s)
prelude =
    Dict.fromList
        [ ( "fail", fn1 (\msg -> refuse (toStr msg)) )
        , ( "otherwise", Bool True )
        , ( "must"
          , fn2
                (\x msg ->
                    if isNull x then
                        refuse (toStr msg)

                    else
                        succeed x
                )
          )
        , ( "fmt", fn2 (\text xs -> list xs |> map (\values -> Str (fmt (toStr text) values))) )
        , ( "not", pure1 (\x -> Bool (not (truthy x))) )
        , ( "id", pure1 identity )
        , ( "str", pure1 (\x -> Str (toStr x)) )
        , ( "map", fn2 (\f xs -> list xs |> andThen (traverse (apply f)) |> map List) )
        , ( "mapi", fn2 (\f xs -> list xs |> andThen (indexed (\i x -> apply f x |> andThen (\g -> apply g (int i)))) |> map List) )
        , ( "each", fn2 (\f xs -> list xs |> andThen (traverse (apply f)) |> map (\_ -> Null)) )
        , ( "eachi", fn2 (\f xs -> list xs |> andThen (indexed (\i x -> apply f x |> andThen (\g -> apply g (int i)))) |> map (\_ -> Null)) )
        , ( "filter", fn2 (\f xs -> list xs |> andThen (keeping f) |> map List) )
        , ( "find", fn2 (\f xs -> list xs |> andThen (firstWhere f) |> map (Maybe.withDefault Null)) )
        , ( "all", fn2 (\f xs -> list xs |> andThen (firstWhere (negated f)) |> map (\found -> Bool (found == Nothing))) )
        , ( "any", fn2 (\f xs -> list xs |> andThen (firstWhere f) |> map (\found -> Bool (found /= Nothing))) )
        , ( "foldl", fn3 (\f z xs -> list xs |> andThen (Mooi.fold (\acc x -> apply f acc |> andThen (\g -> apply g x)) z)) )
        , ( "foldr", fn3 (\f z xs -> list xs |> andThen (\values -> Mooi.fold (\acc x -> apply f x |> andThen (\g -> apply g acc)) z (List.reverse values))) )
        , ( "zipWith", fn3 (\f a b -> list2 a b |> andThen (\( xs, ys ) -> traverse (\( x, y ) -> apply f x |> andThen (\g -> apply g y)) (zip xs ys)) |> map List) )
        , ( "zip", fn2 (\a b -> list2 a b |> map (\( xs, ys ) -> List (List.map (\( x, y ) -> List [ x, y ]) (zip xs ys)))) )
        , ( "replicate", fn2 (\n x -> number n |> map (\k -> List (List.repeat (round k) x))) )
        , ( "compact", fn1 (\xs -> list xs |> map (\values -> List (List.filter (\x -> not (isNull x)) values))) )
        , ( "indices", fn1 (\xs -> list xs |> map (\values -> List (List.indexedMap (\i _ -> int i) values))) )
        , ( "reverse", fn1 (\xs -> list xs |> map (\values -> List (List.reverse values))) )
        , ( "concat", fn1 (\xss -> list xss |> map (\values -> List (List.concatMap flat values))) )
        , ( "concatMap", fn2 (\f xs -> list xs |> andThen (traverse (apply f)) |> map (\values -> List (List.concatMap flat values))) )
        , ( "length", fn1 (\xs -> list xs |> map (\values -> int (List.length values))) )
        , ( "head", fn1 (\xs -> list xs |> map (\values -> Maybe.withDefault Null (List.head values))) )
        , ( "at", fn2 (\xs i -> list2 xs (List []) |> andThen (\( values, _ ) -> number i |> map (\k -> Maybe.withDefault Null (List.head (List.drop (round k) values))))) )
        , ( "take", fn2 (\n xs -> number n |> andThen (\k -> list xs |> map (\values -> List (List.take (round k) values)))) )
        , ( "drop", fn2 (\n xs -> number n |> andThen (\k -> list xs |> map (\values -> List (List.drop (round k) values)))) )
        , ( "sum", fn1 (\xs -> list xs |> andThen (traverse number) |> map (\ns -> Num (List.sum ns))) )
        , ( "range", fn1 (\n -> number n |> map (\k -> List (List.map int (List.range 0 (round k - 1))))) )
        , ( "member", fn2 (\x xs -> list xs |> map (\values -> Bool (List.any (same x) values))) )
        , ( "indexOf"
          , fn2
                (\x xs ->
                    list xs
                        |> map
                            (\values ->
                                case List.filter (\( _, y ) -> same x y) (List.indexedMap Tuple.pair values) of
                                    ( i, _ ) :: _ ->
                                        int i

                                    [] ->
                                        Null
                            )
                )
          )
        ]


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


list2 : Value s -> Value s -> M s ( List (Value s), List (Value s) )
list2 a b =
    list a |> andThen (\xs -> list b |> map (\ys -> ( xs, ys )))


number : Value s -> M s Float
number v =
    case v of
        Num n ->
            succeed n

        _ ->
            broken ("a number was wanted, not " ++ Mooi.describe v)


{-| A list of lists, flattened once: what is not a list stays as it is.
-}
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


indexed : (Int -> a -> M s b) -> List a -> M s (List b)
indexed f values =
    traverse (\( i, x ) -> f i x) (List.indexedMap Tuple.pair values)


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
            first ++ String.concat (List.map2 (\piece v -> v ++ piece) rest (List.map toStr values ++ List.repeat (List.length rest) "undefined"))

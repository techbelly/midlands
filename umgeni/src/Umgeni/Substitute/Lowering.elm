module Umgeni.Substitute.Lowering exposing
    ( Lowering, run
    , succeed, fail, fromResult, nextNumber
    , map, map2, map3, andThen, traverse
    )

{-| Something made while a family is lowered (Umgeni.Substitute).

Two things go along with whatever is being made. It may fail, since a
family can ask for what cannot be compiled. And each time one process
becomes another, the code written in place needs names of its own, so the
becomings are numbered, each taking the next number.

-}

import Mooi exposing (Error)


type Lowering a
    = Lowering (Int -> Result Error ( a, Int ))


{-| What was made, the numbering begun at 0.
-}
run : Lowering a -> Result Error a
run (Lowering from) =
    Result.map Tuple.first (from 0)


succeed : a -> Lowering a
succeed a =
    Lowering (\number -> Ok ( a, number ))


fail : Error -> Lowering a
fail why =
    Lowering (\_ -> Err why)


fromResult : Result Error a -> Lowering a
fromResult result =
    Lowering (\number -> Result.map (\a -> ( a, number )) result)


{-| A number no earlier becoming has had.
-}
nextNumber : Lowering Int
nextNumber =
    Lowering (\number -> Ok ( number, number + 1 ))


map : (a -> b) -> Lowering a -> Lowering b
map f (Lowering from) =
    Lowering (\number -> Result.map (Tuple.mapFirst f) (from number))


andThen : (a -> Lowering b) -> Lowering a -> Lowering b
andThen next (Lowering from) =
    Lowering
        (\number ->
            from number
                |> Result.andThen
                    (\( a, after ) ->
                        let
                            (Lowering rest) =
                                next a
                        in
                        rest after
                    )
        )


{-| One, and then another, numbered in that order.
-}
map2 : (a -> b -> c) -> Lowering a -> Lowering b -> Lowering c
map2 f first second =
    first |> andThen (\a -> map (f a) second)


map3 : (a -> b -> c -> d) -> Lowering a -> Lowering b -> Lowering c -> Lowering d
map3 f first second third =
    map2 f first second |> andThen (\withThird -> map withThird third)


{-| Each in turn, first to last.
-}
traverse : (a -> Lowering b) -> List a -> Lowering (List b)
traverse f list =
    List.foldr (\x rest -> map2 (::) (f x) rest) (succeed []) list

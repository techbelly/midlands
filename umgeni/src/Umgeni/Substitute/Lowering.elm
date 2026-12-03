module Umgeni.Substitute.Lowering exposing
    ( Lowering
    , andThen
    , fail
    , fromResult
    , map
    , map2
    , map3
    , nextNumber
    , run
    , succeed
    , traverse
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
succeed made =
    Lowering (\number -> Ok ( made, number ))


fail : Error -> Lowering a
fail why =
    Lowering (\_ -> Err why)


fromResult : Result Error a -> Lowering a
fromResult result =
    Lowering (\number -> Result.map (\made -> ( made, number )) result)


{-| A number no earlier becoming has had.
-}
nextNumber : Lowering Int
nextNumber =
    Lowering (\number -> Ok ( number, number + 1 ))


map : (a -> b) -> Lowering a -> Lowering b
map function (Lowering from) =
    Lowering (\number -> Result.map (Tuple.mapFirst function) (from number))


andThen : (a -> Lowering b) -> Lowering a -> Lowering b
andThen next (Lowering from) =
    Lowering
        (\number ->
            from number
                |> Result.andThen
                    (\( made, after ) ->
                        let
                            (Lowering rest) =
                                next made
                        in
                        rest after
                    )
        )


{-| One, and then another, numbered in that order.
-}
map2 : (a -> b -> c) -> Lowering a -> Lowering b -> Lowering c
map2 function first second =
    first |> andThen (\made -> map (function made) second)


map3 : (a -> b -> c -> d) -> Lowering a -> Lowering b -> Lowering c -> Lowering d
map3 function first second third =
    map2 function first second |> andThen (\withThird -> map withThird third)


{-| Each in turn, first to last.
-}
traverse : (a -> Lowering b) -> List a -> Lowering (List b)
traverse lower list =
    List.foldr (\item rest -> map2 (::) (lower item) rest) (succeed []) list

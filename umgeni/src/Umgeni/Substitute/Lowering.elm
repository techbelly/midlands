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

import Mooi exposing (Error)


{-| Something made while a family is lowered: it may fail, and each becoming takes the next number.
-}
type Lowering a
    = Lowering (Int -> Result Error ( a, Int ))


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


map2 : (a -> b -> c) -> Lowering a -> Lowering b -> Lowering c
map2 function first second =
    first |> andThen (\made -> map (function made) second)


map3 : (a -> b -> c -> d) -> Lowering a -> Lowering b -> Lowering c -> Lowering d
map3 function first second third =
    map2 function first second |> andThen (\withThird -> map withThird third)


traverse : (a -> Lowering b) -> List a -> Lowering (List b)
traverse lower list =
    List.foldr (\item rest -> map2 (::) (lower item) rest) (succeed []) list

module Umgeni.Dual.Numbers exposing (duals)

import Mooi exposing (Value(..))
import Umgeni.Concrete exposing (Numbers)
import Umgeni.Dual exposing (Base, Dual, arithmetic)
import Umgeni.Scalar as Scalar


onNumbers : Base Float
onNumbers =
    { num = identity
    , bin = \op -> (Scalar.binary op).apply
    , un = \op -> (Scalar.unary op).apply
    , select =
        \condition then_ else_ ->
            if condition /= 0 then
                then_

            else
                else_
    , zero = \_ -> False
    }


{-| Duals in so many directions; a token holds the values first, then each direction's derivatives.
-}
duals : Int -> Numbers s
duals directions =
    let
        rules =
            arithmetic directions onNumbers
    in
    { num = \value -> held (rules.num value)
    , bin = \op a b -> held (rules.bin op (dual a) (dual b))
    , un = \op a -> held (rules.un op (dual a))
    , truth = \condition -> (dual condition).value /= 0
    , read = read directions
    , write = write directions
    }


held : Dual Float -> Value s
held dualNumber =
    List (List.map Num (numbersOf dualNumber))


numbersOf : Dual Float -> List Float
numbersOf dualNumber =
    dualNumber.value :: dualNumber.derivatives


dual : Value s -> Dual Float
dual list =
    case list of
        List ((Num value) :: derivatives) ->
            { value = value, derivatives = List.map number derivatives }

        _ ->
            { value = 0 / 0, derivatives = [] }


number : Value s -> Float
number value =
    case value of
        Num float ->
            float

        _ ->
            0 / 0


read : Int -> List Float -> Result String (List (Value s))
read directions token =
    let
        each =
            1 + directions

        width =
            List.length token // each
    in
    if width * each /= List.length token then
        Err
            ("a dual token in "
                ++ String.fromInt directions
                ++ " directions has "
                ++ String.fromInt each
                ++ " numbers a scalar, not "
                ++ String.fromInt (List.length token)
                ++ " in all"
            )

    else
        Ok (List.map (\column -> List (List.map Num column)) (transpose width (rows width token)))


write : Int -> List (Value s) -> List Float
write directions scalars =
    List.map (\scalar -> numbersOf (dual scalar)) scalars
        |> transpose (1 + directions)
        |> List.concat


rows : Int -> List a -> List (List a)
rows width list =
    if width <= 0 || List.isEmpty list then
        []

    else
        List.take width list :: rows width (List.drop width list)


transpose : Int -> List (List a) -> List (List a)
transpose width lists =
    if width <= 0 then
        []

    else
        List.filterMap List.head lists :: transpose (width - 1) (List.map (List.drop 1) lists)

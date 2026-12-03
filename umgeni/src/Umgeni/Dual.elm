module Umgeni.Dual exposing (Arithmetic, Base, Dual, arithmetic, duals, onNumbers)

{-| Dual numbers: a value together with how fast it moves along each of n
directions.

Read Nile's meaning with these in place of the reals (Umgeni.Concrete) and
every output of a kernel comes with its derivatives. The equations are the
interpreter's, unchanged; only what a number is has changed.

Six operators have a derivative to say: + − × / negation and √. A
comparison, a truth value, ⌊ ⌋ and ⌈ ⌉ stand still wherever they have a
derivative at all, and a choice follows the value, so what comes out is
the derivative of the branch that was taken.

Where a function has no derivative the answer says so: √ at 0 of something
that moves is ±∞, and what is worked out from that may be NaN. √ of what
does not move is still, though, even at 0, where the rule would say 0/0.

The rules are written once, over whatever the value and the derivatives
are themselves made of (a `Base`). Here that is numbers. It could as well
be expressions, which is how a library is compiled as its own derivative.

In a token of w numbers the values come first and then each direction's w
derivatives, so a field is where it was on the reals.

-}

import Mooi exposing (Value(..))
import Umgeni.Concrete exposing (Numbers)
import Umgeni.Scalar as Scalar


type alias Dual b =
    { value : b
    , derivatives : List b
    }


{-| What the value and the derivatives are made of. `zero` says that one
is known to be zero without working anything out: never, for a number met
as the program runs; a literal 0, for an expression. Where it is known,
the rules leave out what would only add zero or multiply by it.
-}
type alias Base b =
    { num : Float -> b
    , bin : String -> b -> b -> b
    , un : String -> b -> b
    , select : b -> b -> b -> b
    , zero : b -> Bool
    }


type alias Arithmetic b =
    { num : Float -> Dual b
    , bin : String -> Dual b -> Dual b -> Dual b
    , un : String -> Dual b -> Dual b
    , select : Dual b -> Dual b -> Dual b -> Dual b
    }



-- THE RULES


{-| Arithmetic on duals in so many directions, over a base.
-}
arithmetic : Int -> Base b -> Arithmetic b
arithmetic directions base =
    { num = \value -> still directions base (base.num value)
    , bin = binary directions base
    , un = unary directions base
    , select = select base
    }


{-| What does not move: its derivative is zero in every direction.
-}
still : Int -> Base b -> b -> Dual b
still directions base value =
    { value = value, derivatives = List.repeat directions (base.num 0) }


binary : Int -> Base b -> String -> Dual b -> Dual b -> Dual b
binary directions base op a b =
    let
        value =
            base.bin op a.value b.value

        moving rule =
            { value = value, derivatives = List.map2 rule a.derivatives b.derivatives }
    in
    case op of
        "add" ->
            moving (add base)

        "sub" ->
            moving (sub base)

        "mul" ->
            -- (ab)' = a'b + ab'
            moving (\da db -> add base (mul base da b.value) (mul base a.value db))

        "div" ->
            -- (a/b)' = (a' − (a/b) b') / b
            moving (\da db -> div base (sub base da (mul base value db)) b.value)

        _ ->
            still directions base value


unary : Int -> Base b -> String -> Dual b -> Dual b
unary directions base op a =
    let
        value =
            base.un op a.value

        zero =
            base.num 0

        moving rule =
            { value = value, derivatives = List.map (whereMoving base rule) a.derivatives }
    in
    case op of
        "neg" ->
            moving (base.un "neg")

        "sqrt" ->
            -- (√a)' = a' / 2√a, and nothing where a does not move
            moving
                (\da ->
                    base.select (base.bin "eq" da zero) zero (base.bin "div" da (base.bin "mul" (base.num 2) value))
                )

        _ ->
            still directions base value


{-| A rule for a derivative, kept for one that may move: what is known to
be zero stays zero, with nothing worked out.
-}
whereMoving : Base b -> (b -> b) -> b -> b
whereMoving base rule derivative =
    if base.zero derivative then
        base.num 0

    else
        rule derivative


{-| A choice moves as the branch taken moves.
-}
select : Base b -> Dual b -> Dual b -> Dual b -> Dual b
select base condition a b =
    let
        chosen da db =
            if base.zero da && base.zero db then
                base.num 0

            else
                base.select condition.value da db
    in
    { value = base.select condition.value a.value b.value
    , derivatives = List.map2 chosen a.derivatives b.derivatives
    }


add : Base b -> b -> b -> b
add base x y =
    if base.zero x then
        y

    else if base.zero y then
        x

    else
        base.bin "add" x y


sub : Base b -> b -> b -> b
sub base x y =
    if base.zero y then
        x

    else
        base.bin "sub" x y


mul : Base b -> b -> b -> b
mul base x y =
    if base.zero x || base.zero y then
        base.num 0

    else
        base.bin "mul" x y


div : Base b -> b -> b -> b
div base x y =
    if base.zero x then
        base.num 0

    else
        base.bin "div" x y


{-| Numbers as a base: nothing is known to be zero before it is met.
-}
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



-- A KIND OF NUMBER, FOR THE INTERPRETER


{-| Duals of numbers in so many directions, as Umgeni.Concrete takes a
kind of number. The equations hold one as a list: its value, then its
derivatives.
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


{-| A dual's numbers: its value, then its derivatives.
-}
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


{-| A token's numbers as duals: the values come first, then each
direction's derivatives of them, so w duals in n directions are w(1 + n)
numbers.
-}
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


{-| A list cut into rows of so many.
-}
rows : Int -> List a -> List (List a)
rows width list =
    if width <= 0 || List.isEmpty list then
        []

    else
        List.take width list :: rows width (List.drop width list)


{-| Rows of so many made columns: the first of each row, then the second
of each, and so on.
-}
transpose : Int -> List (List a) -> List (List a)
transpose width lists =
    if width <= 0 then
        []

    else
        List.filterMap List.head lists :: transpose (width - 1) (List.map (List.drop 1) lists)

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
    { v : b
    , d : List b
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


{-| Arithmetic on duals in n directions, over a base.
-}
arithmetic : Int -> Base b -> Arithmetic b
arithmetic n base =
    let
        zero =
            base.num 0

        constant v =
            { v = v, d = List.repeat n zero }

        add x y =
            if base.zero x then
                y

            else if base.zero y then
                x

            else
                base.bin "add" x y

        sub x y =
            if base.zero y then
                x

            else
                base.bin "sub" x y

        mul x y =
            if base.zero x || base.zero y then
                zero

            else
                base.bin "mul" x y

        div x y =
            if base.zero x then
                zero

            else
                base.bin "div" x y

        each a b rule =
            List.map2 rule a.d b.d
    in
    { num = \v -> constant (base.num v)
    , bin =
        \op a b ->
            let
                v =
                    base.bin op a.v b.v
            in
            case op of
                "add" ->
                    { v = v, d = each a b add }

                "sub" ->
                    { v = v, d = each a b sub }

                "mul" ->
                    -- (ab)' = a'b + ab'
                    { v = v, d = each a b (\da db -> add (mul da b.v) (mul a.v db)) }

                "div" ->
                    -- (a/b)' = (a' − (a/b) b') / b
                    { v = v, d = each a b (\da db -> div (sub da (mul v db)) b.v) }

                _ ->
                    constant v
    , un =
        \op a ->
            let
                v =
                    base.un op a.v
            in
            case op of
                "neg" ->
                    { v = v
                    , d =
                        List.map
                            (\da ->
                                if base.zero da then
                                    zero

                                else
                                    base.un "neg" da
                            )
                            a.d
                    }

                "sqrt" ->
                    -- (√a)' = a' / 2√a, and nothing where a does not move
                    { v = v
                    , d =
                        List.map
                            (\da ->
                                if base.zero da then
                                    zero

                                else
                                    base.select (base.bin "eq" da zero) zero (base.bin "div" da (base.bin "mul" (base.num 2) v))
                            )
                            a.d
                    }

                _ ->
                    constant v
    , select =
        \c a b ->
            { v = base.select c.v a.v b.v
            , d =
                each a
                    b
                    (\da db ->
                        if base.zero da && base.zero db then
                            zero

                        else
                            base.select c.v da db
                    )
            }
    }


{-| Numbers as a base: nothing is known to be zero before it is met.
-}
onNumbers : Base Float
onNumbers =
    { num = identity
    , bin = \op -> (Scalar.binary op).apply
    , un = \op -> (Scalar.unary op).apply
    , select =
        \c a b ->
            if c /= 0 then
                a

            else
                b
    , zero = \_ -> False
    }



-- A KIND OF NUMBER, FOR THE INTERPRETER


{-| Duals of numbers in n directions, as Umgeni.Concrete takes a kind of
number. The equations hold one as a list: its value, then its derivatives.
-}
duals : Int -> Numbers s
duals n =
    let
        rules =
            arithmetic n onNumbers
    in
    { num = \v -> held (rules.num v)
    , bin = \op a b -> held (rules.bin op (dual a) (dual b))
    , un = \op a -> held (rules.un op (dual a))
    , truth = \c -> (dual c).v /= 0
    , read = read n
    , write = write n
    }


held : Dual Float -> Value s
held x =
    List (List.map Num (x.v :: x.d))


dual : Value s -> Dual Float
dual held_ =
    case held_ of
        List ((Num v) :: derivatives) ->
            { v = v, d = List.map number derivatives }

        _ ->
            { v = 0 / 0, d = [] }


number : Value s -> Float
number v =
    case v of
        Num n ->
            n

        _ ->
            0 / 0


{-| A token of w(1 + n) numbers as w duals: the values, then each
direction's derivatives of them.
-}
read : Int -> List Float -> Result String (List (Value s))
read n token =
    let
        w =
            List.length token // (1 + n)
    in
    if w * (1 + n) /= List.length token then
        Err ("a dual token in " ++ String.fromInt n ++ " directions has " ++ String.fromInt (1 + n) ++ " numbers a scalar, not " ++ String.fromInt (List.length token) ++ " in all")

    else
        Ok (List.map (\column -> List (List.map Num column)) (transpose w (rows w token)))


write : Int -> List (Value s) -> List Float
write n scalars =
    List.map (\x -> x.v :: x.d) (List.map dual scalars)
        |> transpose (1 + n)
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

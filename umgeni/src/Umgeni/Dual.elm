module Umgeni.Dual exposing (Arithmetic, Base, Dual, arithmetic, still)


type alias Dual b =
    { value : b
    , derivatives : List b
    }


{-| What the value and the derivatives are made of; `zero` says one is known to be zero.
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
            moving (\da db -> add base (mul base da b.value) (mul base a.value db))

        "div" ->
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
            moving
                (\da ->
                    base.select (base.bin "eq" da zero) zero (base.bin "div" da (base.bin "mul" (base.num 2) value))
                )

        _ ->
            still directions base value


{-| A rule for a derivative, kept for one that may move: what is known to be zero stays zero.
-}
whereMoving : Base b -> (b -> b) -> b -> b
whereMoving base rule derivative =
    if base.zero derivative then
        base.num 0

    else
        rule derivative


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

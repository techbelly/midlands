module Umgeni.CLike exposing (Dialect, condition, expression, sanitize)

{-| Scalar expressions as text in a C-like language. JavaScript and WGSL
differ only in spelling, and a `Dialect` is the spelling.

A comparison is a truth value in the language's own terms where one is
wanted (an `if`, a select) and 1 or 0 where a number is.

-}

import Umgeni.Ir exposing (ScalarExpr(..))
import Umgeni.Scalar as Scalar exposing (Class(..))


type alias Dialect =
    { number : Float -> String
    , leaf :
        ScalarExpr
        -> String -- a slot or a local
    , ofBool :
        String
        -> String -- a truth value where a number is wanted
    , truthy :
        String
        -> String -- a number where a truth value is wanted
    , select : String -> String -> String -> String
    , function : String -> String
    , eq : String
    , ne : String
    , boolCond : Bool -- conditions in the language's own truth values; or always by way of a number
    }


{-| A name as Nile wrote it, made legal: the prime of a primed local and
the # of a name the compiler made up become underscores. Each back end
puts a letter of its own in front, since no Nile name starts with one.
-}
sanitize : String -> String
sanitize name =
    name |> String.replace "'" "_p" |> String.replace "#" "_"


expression : Dialect -> ScalarExpr -> String
expression dialect scalar =
    case scalar of
        Const value ->
            dialect.number value

        Bin op a b ->
            let
                operator =
                    Scalar.binary op
            in
            if operator.class == Arith then
                "(" ++ expression dialect a ++ " " ++ operator.symbol ++ " " ++ expression dialect b ++ ")"

            else
                dialect.ofBool (truth dialect scalar)

        Un op a ->
            let
                operator =
                    Scalar.unary op
            in
            case operator.class of
                Arith ->
                    "(" ++ operator.symbol ++ expression dialect a ++ ")"

                Function ->
                    dialect.function operator.symbol ++ "(" ++ expression dialect a ++ ")"

                _ ->
                    dialect.ofBool (truth dialect scalar)

        Select cond then_ else_ ->
            dialect.select (condition dialect cond) (expression dialect then_) (expression dialect else_)

        _ ->
            dialect.leaf scalar


{-| An expression where a condition is wanted: of an `if`, or a select.
-}
condition : Dialect -> ScalarExpr -> String
condition dialect scalar =
    if dialect.boolCond then
        truth dialect scalar

    else
        dialect.truthy (expression dialect scalar)


{-| An expression as a truth value of the language's own.
-}
truth : Dialect -> ScalarExpr -> String
truth dialect scalar =
    case scalar of
        Bin op a b ->
            case (Scalar.binary op).class of
                Compare ->
                    "(" ++ expression dialect a ++ " " ++ comparison dialect op ++ " " ++ expression dialect b ++ ")"

                Logic ->
                    "(" ++ truth dialect a ++ " " ++ (Scalar.binary op).symbol ++ " " ++ truth dialect b ++ ")"

                _ ->
                    dialect.truthy (expression dialect scalar)

        Un "not" a ->
            "!" ++ truth dialect a

        Const value ->
            if value /= 0 then
                "true"

            else
                "false"

        _ ->
            dialect.truthy (expression dialect scalar)


{-| A comparison's sign. The dialect has its own for equal and not equal;
the rest are the same in every C-like language.
-}
comparison : Dialect -> String -> String
comparison dialect op =
    case op of
        "eq" ->
            dialect.eq

        "ne" ->
            dialect.ne

        _ ->
            (Scalar.binary op).symbol

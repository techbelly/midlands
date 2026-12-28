module Umgeni.CLike exposing (Dialect, condition, expression, sanitize)

import Umgeni.Ir exposing (ScalarExpr(..))
import Umgeni.Scalar as Scalar exposing (Class(..))


{-| A language's spellings: `ofBool` makes a truth value a number, `truthy` a number a truth value.
-}
type alias Dialect =
    { number : Float -> String
    , leaf : ScalarExpr -> String
    , ofBool : String -> String
    , truthy : String -> String
    , select : String -> String -> String -> String
    , function : String -> String
    , eq : String
    , ne : String
    , boolCond : Bool
    }


{-| A name as Nile wrote it, made legal: its prime and the compiler's # become underscores.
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


condition : Dialect -> ScalarExpr -> String
condition dialect scalar =
    if dialect.boolCond then
        truth dialect scalar

    else
        dialect.truthy (expression dialect scalar)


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


comparison : Dialect -> String -> String
comparison dialect op =
    case op of
        "eq" ->
            dialect.eq

        "ne" ->
            dialect.ne

        _ ->
            (Scalar.binary op).symbol

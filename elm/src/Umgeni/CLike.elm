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
    , leaf : ScalarExpr -> String -- a slot or a local
    , ofBool : String -> String -- a truth value where a number is wanted
    , truthy : String -> String -- a number where a truth value is wanted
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
expression d e =
    case e of
        Const value ->
            d.number value

        Bin op a b ->
            let
                is =
                    Scalar.binary op
            in
            if is.class == Arith then
                "(" ++ expression d a ++ " " ++ is.symbol ++ " " ++ expression d b ++ ")"

            else
                d.ofBool (truth d e)

        Un op a ->
            let
                is =
                    Scalar.unary op
            in
            case is.class of
                Arith ->
                    "(" ++ is.symbol ++ expression d a ++ ")"

                Function ->
                    d.function is.symbol ++ "(" ++ expression d a ++ ")"

                _ ->
                    d.ofBool (truth d e)

        Select cond then_ else_ ->
            d.select (condition d cond) (expression d then_) (expression d else_)

        _ ->
            d.leaf e


{-| An expression where a condition is wanted: of an `if`, or a select.
-}
condition : Dialect -> ScalarExpr -> String
condition d e =
    if d.boolCond then
        truth d e

    else
        d.truthy (expression d e)


{-| An expression as a truth value of the language's own.
-}
truth : Dialect -> ScalarExpr -> String
truth d e =
    let
        number () =
            d.truthy (expression d e)
    in
    case e of
        Bin op a b ->
            let
                is =
                    Scalar.binary op
            in
            case is.class of
                Compare ->
                    let
                        symbol =
                            if op == "eq" then
                                d.eq

                            else if op == "ne" then
                                d.ne

                            else
                                is.symbol
                    in
                    "(" ++ expression d a ++ " " ++ symbol ++ " " ++ expression d b ++ ")"

                Logic ->
                    "(" ++ truth d a ++ " " ++ is.symbol ++ " " ++ truth d b ++ ")"

                _ ->
                    number ()

        Un "not" a ->
            "!" ++ truth d a

        Const value ->
            if value /= 0 then
                "true"

            else
                "false"

        _ ->
            number ()

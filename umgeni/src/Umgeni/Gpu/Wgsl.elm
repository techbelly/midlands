module Umgeni.Gpu.Wgsl exposing (expression, local, nth, overParams, statements, workgroupSize)

{-| A kernel's statements as WGSL, the GPU's shading language.

The IR goes over almost as it stands: arithmetic on numbers, `if`, and
locals bound once. Whoever is writing a shader says how a parameter, a
state slot and an input slot are spelled there and what `>>` and `<<` come
to (the kernel's `Slots`). This module knows WGSL's own spellings, and
Umgeni.CLike.Statements writes the statements with them.

Two things differ from JavaScript. A comparison in WGSL is a `bool` and
not a number, so where a number is wanted it becomes 1.0 or 0.0 by
`select`. And WGSL works in 32-bit floats where the CPU works in 64, so
what the GPU draws is compared with the CPU's within a tolerance, never
bit for bit.

-}

import Set exposing (Set)
import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.CLike.Statements as Statements exposing (Slots)
import Umgeni.Ir as Ir exposing (ScalarExpr(..), Stmt(..))


{-| How many threads the GPU runs in a group: every shader says so, and a
host divides by it to know how many groups to ask for.
-}
workgroupSize : Int
workgroupSize =
    64


{-| The statements at an indent. A local that is assigned again later (a
primed state local) is a `var`; every other is a `let`.
-}
statements : Slots -> String -> List Stmt -> String
statements slots indent stmts =
    let
        assignedAgain =
            assigned stmts

        bind name =
            if Set.member name assignedAgain then
                "var " ++ slots.local name

            else
                "let " ++ slots.local name
    in
    Statements.statements { dialect = dialect slots, slots = slots, bind = bind, before = \_ -> [] } indent stmts


assigned : List Stmt -> Set String
assigned stmts =
    List.filterMap
        (\st ->
            case st of
                Assign name _ ->
                    Just name

                _ ->
                    Nothing
        )
        (Ir.allStmts stmts)
        |> Set.fromList


expression : Slots -> ScalarExpr -> String
expression slots =
    CLike.expression (dialect slots)


{-| An expression that may read parameters alone (a stage's argument is
worked out before any token), spelled as given; or the kind of slot it
reads that it may not, for whoever asked to word the refusal.
-}
overParams : (Int -> String) -> ScalarExpr -> Result String String
overParams param e =
    let
        misplaced node =
            case node of
                State _ ->
                    Just "state"

                Input _ ->
                    Just "input"

                _ ->
                    Nothing
    in
    case List.head (List.filterMap misplaced (Ir.allNodes e)) of
        Just kind ->
            Err kind

        Nothing ->
            Ok
                (expression
                    { param = param
                    , state = \_ -> ""
                    , input = \_ -> ""
                    , local = local
                    , emit = \_ _ -> ""
                    , feed = \_ _ -> ""
                    , tailFeed = \_ _ -> ""
                    }
                    e
                )


{-| WGSL's spellings.
-}
dialect : Slots -> Dialect
dialect slots =
    { number = number
    , leaf = Statements.leaf slots
    , ofBool = \b -> "select(0.0, 1.0, " ++ b ++ ")"
    , truthy = \x -> "(" ++ x ++ " != 0.0)"
    , select = \b x y -> "select(" ++ y ++ ", " ++ x ++ ", " ++ b ++ ")"
    , function = identity
    , eq = "=="
    , ne = "!="
    , boolCond = True
    }


{-| A number as a WGSL float: a whole number needs its `.0`, or WGSL takes
it for an integer.
-}
number : Float -> String
number v =
    if toFloat (floor v) == v && abs v < 1.0e15 then
        if v < 0 then
            "(-" ++ String.fromFloat (abs v) ++ ".0)"

        else
            String.fromFloat (abs v) ++ ".0"

    else if v < 0 then
        "(" ++ String.fromFloat v ++ ")"

    else
        String.fromFloat v


{-| A slot spelled as whatever is in that place of a list: how a kernel
reads a token whose values someone before it has named.
-}
nth : List String -> Int -> String
nth names index =
    Maybe.withDefault "undefined" (List.head (List.drop index names))


{-| A local as WGSL spells it. The letter in front is `v` and not `_`:
WGSL keeps names that start with two underscores for itself, and `#cse0`
would otherwise become one.
-}
local : String -> String
local name =
    "v" ++ CLike.sanitize name

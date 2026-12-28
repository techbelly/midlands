module Umgeni.Gpu.Wgsl exposing (expression, local, nth, overParams, statements, workgroupSize)

import Set exposing (Set)
import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.CLike.Statements as Statements exposing (Slots)
import Umgeni.Ir as Ir exposing (ScalarExpr(..), Statement(..))


workgroupSize : Int
workgroupSize =
    64


statements : Slots -> String -> List Statement -> String
statements slots indent block =
    let
        assignedAgain =
            assigned block

        bind name =
            if Set.member name assignedAgain then
                "var " ++ slots.local name

            else
                "let " ++ slots.local name
    in
    Statements.statements
        { dialect = dialect (Statements.leaf slots), slots = slots, bind = bind, before = \_ -> [] }
        indent
        block


assigned : List Statement -> Set String
assigned block =
    List.filterMap
        (\statement ->
            case statement of
                Assign name _ ->
                    Just name

                _ ->
                    Nothing
        )
        (Ir.allStatements block)
        |> Set.fromList


expression : Slots -> ScalarExpr -> String
expression slots =
    CLike.expression (dialect (Statements.leaf slots))


{-| An expression that reads parameters alone, as WGSL; or the kind of slot it reads that it may not.
-}
overParams : (Int -> String) -> ScalarExpr -> Result String String
overParams param scalar =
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
    case List.head (List.filterMap misplaced (Ir.allNodes scalar)) of
        Just kind ->
            Err kind

        Nothing ->
            Ok (CLike.expression (dialect (Statements.leafOverParams { param = param, local = local })) scalar)


dialect : (ScalarExpr -> String) -> Dialect
dialect leaf =
    { number = number
    , leaf = leaf
    , ofBool = \truth -> "select(0.0, 1.0, " ++ truth ++ ")"
    , truthy = \value -> "(" ++ value ++ " != 0.0)"
    , select = \condition then_ else_ -> "select(" ++ else_ ++ ", " ++ then_ ++ ", " ++ condition ++ ")"
    , function = identity
    , eq = "=="
    , ne = "!="
    , boolCond = True
    }


number : Float -> String
number value =
    if toFloat (floor value) == value && abs value < 1.0e15 then
        if value < 0 then
            "(-" ++ String.fromFloat (abs value) ++ ".0)"

        else
            String.fromFloat (abs value) ++ ".0"

    else if value < 0 then
        "(" ++ String.fromFloat value ++ ")"

    else
        String.fromFloat value


{-| A slot spelled as whatever is in that place of a list of names.
-}
nth : List String -> Int -> String
nth names index =
    Maybe.withDefault "undefined" (List.head (List.drop index names))


local : String -> String
local name =
    "v" ++ CLike.sanitize name

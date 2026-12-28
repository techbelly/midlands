module Umgeni.CLike.Statements exposing (Slots, Writer, leaf, leafOverParams, statements)

import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.Ir exposing (ScalarExpr(..), Statement(..))
import Umgeni.Lists as Lists


{-| How a kernel's slots are spelled; its `>>` and `<<` are given the indent to write at first.
-}
type alias Slots =
    { param : Int -> String
    , state : Int -> String
    , input : Int -> String
    , local : String -> String
    , emit : String -> List String -> String
    , feed : String -> List String -> String
    , tailFeed : String -> List String -> String
    }


{-| `bind` spells a local where it is first given a value; `before`, lines to go before a statement.
-}
type alias Writer =
    { dialect : Dialect
    , slots : Slots
    , bind : String -> String
    , before : Statement -> List String
    }


leaf : Slots -> ScalarExpr -> String
leaf slots scalar =
    case scalar of
        Param index ->
            slots.param index

        State index ->
            slots.state index

        Input index ->
            slots.input index

        Local name ->
            slots.local name

        _ ->
            ""


{-| A leaf where there is no kernel to have slots: parameters and locals, spelled as given.
-}
leafOverParams : { param : Int -> String, local : String -> String } -> ScalarExpr -> String
leafOverParams spelled scalar =
    case scalar of
        Param index ->
            spelled.param index

        Local name ->
            spelled.local name

        _ ->
            ""


statements : Writer -> String -> List Statement -> String
statements writer indent block =
    let
        withItsLinesBefore aStatement =
            List.map (\line -> indent ++ line) (writer.before aStatement) ++ statement writer indent aStatement
    in
    Lists.lines (List.concatMap withItsLinesBefore block)


statement : Writer -> String -> Statement -> List String
statement writer indent aStatement =
    let
        text =
            CLike.expression writer.dialect
    in
    case aStatement of
        Let name value ->
            [ indent ++ writer.bind name ++ " = " ++ text value ++ ";" ]

        Assign name value ->
            [ indent ++ writer.slots.local name ++ " = " ++ text value ++ ";" ]

        SetState index value ->
            [ indent ++ writer.slots.state index ++ " = " ++ text value ++ ";" ]

        Emit values ->
            [ writer.slots.emit indent (List.map text values) ]

        Feed values ->
            [ writer.slots.feed indent (List.map text values) ]

        TailFeed values ->
            [ writer.slots.tailFeed indent (List.map text values) ]

        If condition then_ else_ ->
            List.concat
                [ [ indent ++ "if (" ++ CLike.condition writer.dialect condition ++ ") {"
                  , statements writer (indent ++ "  ") then_
                  ]
                , Lists.when (not (List.isEmpty else_))
                    [ indent ++ "} else {"
                    , statements writer (indent ++ "  ") else_
                    ]
                , [ indent ++ "}" ]
                ]

        Forward _ ->
            []

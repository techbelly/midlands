module Umgeni.CLike.Statements exposing (Slots, Writer, leaf, leafOverParams, statements)

{-| A kernel's statements as text in a C-like language. JavaScript and
WGSL write `let`, assignment, `if` and braces alike, so the statements are
written here once, and whoever asks says what differs (a `Writer`): how the
language spells an expression, how it binds a local, and how the kernel's
slots and its `>>` and `<<` are written where it stands.
-}

import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.Ir exposing (ScalarExpr(..), Statement(..))
import Umgeni.Lists as Lists


{-| How a kernel's slots are spelled where it is written, and what its `>>`
and `<<` come to there. The effects are given the indent to write at, since
one may be several lines.
-}
type alias Slots =
    { param : Int -> String
    , state : Int -> String
    , input : Int -> String
    , local : String -> String
    , emit : String -> List String -> String
    , feed : String -> List String -> String
    , tailFeed :
        String
        -> List String
        -> String -- a feed that nothing follows (Umgeni.Pass.Tail)
    }


type alias Writer =
    { dialect : Dialect
    , slots : Slots
    , bind :
        String
        -> String -- a local where it is first given a value: `let _x`, or WGSL's `var vx`
    , before :
        Statement
        -> List String -- lines of the language's own to go before a statement, if it has any
    }


{-| A slot or a local as the slots spell it: what a `Dialect` wants for a
leaf.
-}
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


{-| The same for an expression that is worked out before there is a kernel
to have slots (a stage's argument, a reduction's operator): it reads
parameters and locals, spelled as given, and nothing else.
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


{-| The statements, each on its own lines at the indent, an `if`'s
branches two spaces further in.
-}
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
            -- a mid-stream ⇒ is compiled away before a kernel is done
            []

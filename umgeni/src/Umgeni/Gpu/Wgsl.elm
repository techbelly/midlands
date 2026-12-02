module Umgeni.Gpu.Wgsl exposing (Env, expression, local, nth, overParams, statements, workgroupSize)

{-| A kernel's statements as WGSL, the GPU's shading language.

The IR goes over almost as it stands: arithmetic on numbers, `if`, and
locals bound once. Whoever is writing a shader says how a parameter, a
state slot and an input slot are spelled there and what `>>` and `<<` come
to (an `Env`); this module knows only the statements.

Two things differ from JavaScript. A comparison in WGSL is a `bool` and
not a number, so where a number is wanted it becomes 1.0 or 0.0 by
`select`. And WGSL works in 32-bit floats where the CPU works in 64, so
what the GPU draws is compared with the CPU's within a tolerance, never
bit for bit.

-}

import Set exposing (Set)
import Umgeni.CLike as CLike exposing (Dialect)
import Umgeni.Ir as Ir exposing (ScalarExpr(..), Stmt(..))


{-| How a kernel's slots are spelled in the shader it is written into, and
what its `>>` and `<<` come to there. The effects are given the indent to
write at, since each is several lines.
-}
type alias Env =
    { param : Int -> String
    , state : Int -> String
    , input : Int -> String
    , local : String -> String
    , emit : String -> List String -> String
    , feed : String -> List String -> String
    , tailFeed : String -> List String -> String -- a feed that nothing follows (Umgeni.Pass.Tail)
    }


{-| How many threads the GPU runs in a group: every shader says so, and a
host divides by it to know how many groups to ask for.
-}
workgroupSize : Int
workgroupSize =
    64


statements : Env -> String -> List Stmt -> String
statements env indent stmts =
    block env (assigned stmts) indent stmts


{-| The statements at an indent. A local that is assigned again later (a
primed state local) is a `var`; every other is a `let`.
-}
block : Env -> Set String -> String -> List Stmt -> String
block env mutable indent stmts =
    let
        values =
            List.map (expression env)

        one st =
            case st of
                Let name e ->
                    [ indent
                        ++ (if Set.member name mutable then
                                "var "

                            else
                                "let "
                           )
                        ++ env.local name
                        ++ " = "
                        ++ expression env e
                        ++ ";"
                    ]

                Assign name e ->
                    [ indent ++ env.local name ++ " = " ++ expression env e ++ ";" ]

                SetState index e ->
                    [ indent ++ env.state index ++ " = " ++ expression env e ++ ";" ]

                Emit vs ->
                    [ env.emit indent (values vs) ]

                Feed vs ->
                    [ env.feed indent (values vs) ]

                TailFeed vs ->
                    [ env.tailFeed indent (values vs) ]

                If cond then_ else_ ->
                    List.concat
                        [ [ indent ++ "if (" ++ CLike.condition (dialect env) cond ++ ") {"
                          , block env mutable (indent ++ "  ") then_
                          ]
                        , if List.isEmpty else_ then
                            []

                          else
                            [ indent ++ "} else {"
                            , block env mutable (indent ++ "  ") else_
                            ]
                        , [ indent ++ "}" ]
                        ]

                Forward _ ->
                    -- a mid-stream ⇒ is compiled away before a kernel is done
                    []
    in
    String.join "\n" (List.filter (\line -> line /= "") (List.concatMap one stmts))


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


expression : Env -> ScalarExpr -> String
expression env =
    CLike.expression (dialect env)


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
dialect : Env -> Dialect
dialect env =
    { number = number
    , leaf =
        \e ->
            case e of
                Param i ->
                    env.param i

                State i ->
                    env.state i

                Input i ->
                    env.input i

                Local name ->
                    env.local name

                _ ->
                    ""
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

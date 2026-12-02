module Umgeni.Staged exposing (OpEntry, ProgramInfo, Semantics, Staging, V, fresh, hostFunction, load, run, stageExpr, stageGenerator, stageKernel)

{-| The symbolic domain: scalars are IR expressions and effects are recorded
as IR statements. Running Nile's meaning (nile.mooi) in this domain leaves
scalar IR behind: elaboration as staged interpretation.

The equations are written against a domain D (num, bin, un, select, let,
cell, branch, emit, feed, state, forward), a program P (its types,
operators and processes' parameters), `prim` (a builtin operator on
scalars) and environments. This module is those, for the compiler.

-}

import Dict exposing (Dict)
import Mooi exposing (Error(..), M, Value(..), andThen, fn1, fn2, fn3, pure1, pure2, pure3, succeed)
import Mooi.Prelude
import Set exposing (Set)
import Umgeni.Ir as Ir
import Umgeni.Shape as Shape exposing (ParamGroup, Shape, Stream)


{-| What staging carries along: the statements of the block being recorded
(latest first), and every local name used so far in this kernel.
-}
type Staging
    = Staging
        { block : List V
        , used : Set String
        }


type alias V =
    Value Staging


fresh : Mooi.St Staging
fresh =
    { host = Staging { block = [], used = Set.empty }, once = Dict.empty }


{-| Run something from nothing, for its answer alone.
-}
run : M Staging a -> Result Error a
run m =
    Result.map Tuple.first (m fresh)


record : List ( String, V ) -> V
record fields =
    Rec (Dict.fromList fields)


node : String -> List ( String, V ) -> V
node k fields =
    Rec (Dict.fromList (( "k", Str k ) :: fields))



-- THE DOMAIN


push : V -> M Staging V
push stmt st =
    case st.host of
        Staging s ->
            Ok ( Null, { st | host = Staging { s | block = stmt :: s.block } } )


{-| A name no local of this kernel has yet: a pattern's temporary or a name
declared twice in one scope must not shadow.
-}
freshName : String -> M Staging String
freshName name st =
    case st.host of
        Staging s ->
            let
                try i candidate =
                    if Set.member candidate s.used then
                        try (i + 1) (name ++ "#u" ++ String.fromInt i)

                    else
                        candidate

                n =
                    try 1 name
            in
            Ok ( n, { st | host = Staging { s | used = Set.insert n s.used } } )


{-| The statements an action records, in order; the block being recorded
when it began goes on afterwards as it was.
-}
recording : M Staging a -> M Staging (List V)
recording action st =
    case st.host of
        Staging before ->
            case action { st | host = Staging { before | block = [] } } of
                Ok ( _, after ) ->
                    case after.host of
                        Staging s ->
                            Ok ( List.reverse s.block, { after | host = Staging { s | block = before.block } } )

                Err e ->
                    Err e


text : V -> String
text v =
    case v of
        Str s ->
            s

        _ ->
            Mooi.toStr v


local : String -> V
local name =
    node "local" [ ( "name", Str name ) ]


domain : V
domain =
    record
        [ ( "num", pure1 (\value -> node "const" [ ( "value", value ) ]) )
        , ( "bin", pure3 (\op a b -> node "bin" [ ( "op", op ), ( "a", a ), ( "b", b ) ]) )
        , ( "un", pure2 (\op a -> node "un" [ ( "op", op ), ( "a", a ) ]) )
        , ( "select", pure3 (\cond then_ else_ -> node "select" [ ( "cond", cond ), ( "then", then_ ), ( "else", else_ ) ]) )
        , ( "let"
          , fn2
                (\name expr ->
                    freshName (text name)
                        |> andThen (\n -> push (node "let" [ ( "name", Str n ), ( "expr", expr ) ]) |> Mooi.map (\_ -> local n))
                )
          )
        , ( "cell"
          , fn2
                (\name init ->
                    freshName (text name)
                        |> andThen
                            (\n ->
                                push (node "let" [ ( "name", Str n ), ( "expr", init ) ])
                                    |> Mooi.map
                                        (\_ ->
                                            record
                                                [ ( "get", Fn 0 [] (\_ -> succeed (local n)) )
                                                , ( "set", fn1 (\expr -> push (node "assign" [ ( "name", Str n ), ( "expr", expr ) ])) )
                                                ]
                                        )
                            )
                )
          )
        , ( "branch"
          , fn3
                (\cond then_ else_ ->
                    recording (Mooi.apply then_ Null)
                        |> andThen
                            (\thens ->
                                recording (Mooi.apply else_ Null)
                                    |> andThen (\elses -> push (node "if" [ ( "cond", cond ), ( "then", List thens ), ( "else", List elses ) ]))
                            )
                )
          )
        , ( "emit", fn1 (\values -> push (node "emit" [ ( "values", values ) ])) )
        , ( "feed", fn1 (\values -> push (node "feed" [ ( "values", values ) ])) )
        , ( "state"
          , pure1
                (\index ->
                    record
                        [ ( "get", Fn 0 [] (\_ -> succeed (node "state" [ ( "index", index ) ])) )
                        , ( "set", fn1 (\expr -> push (node "setState" [ ( "index", index ), ( "expr", expr ) ])) )
                        ]
                )
          )
        , ( "forward", fn1 (\stages -> push (node "forward" [ ( "stages", stages ) ])) )
        ]



-- THE BUILTIN OPERATORS, as Nile spells them


binOps : Dict String String
binOps =
    Dict.fromList [ ( "+", "add" ), ( "-", "sub" ), ( "×", "mul" ), ( "/", "div" ), ( "<", "lt" ), ( "≤", "le" ), ( ">", "gt" ), ( "≥", "ge" ), ( "=", "eq" ), ( "≠", "ne" ), ( "∧", "and" ), ( "∨", "or" ) ]


unOps : Dict String String
unOps =
    Dict.fromList [ ( "-_", "neg" ), ( "¬_", "not" ), ( "√_", "sqrt" ), ( "⌊_⌋", "floor" ), ( "⌈_⌉", "ceil" ) ]


prim : V -> V -> M Staging V
prim op args =
    case args of
        List [ a, b ] ->
            succeed (node "bin" [ ( "op", Maybe.withDefault Null (Maybe.map Str (Dict.get (text op) binOps)) ), ( "a", a ), ( "b", b ) ])

        List (a :: _) ->
            succeed (node "un" [ ( "op", Maybe.withDefault Null (Maybe.map Str (Dict.get (text op) unOps)) ), ( "a", a ) ])

        _ ->
            Mooi.broken "a builtin operator was given no arguments"



-- THE PROGRAM, as the equations ask about it


{-| A user operator: its parameters' shapes, its result's, and its body.
-}
type alias OpEntry =
    { params : List ( String, Shape )
    , result : Shape
    , body : V
    }


type alias ProgramInfo =
    { resolve : V -> Result String Shape -- a type of the syntax tree, as a shape
    , op : String -> Maybe OpEntry
    , params : String -> Maybe (Result String (List Shape)) -- a process's parameters' shapes, one for each name
    }


{-| A host function that can refuse: its complaint is the program's fault,
not the compiler's.
-}
hostFunction : Result String V -> M Staging V
hostFunction r =
    case r of
        Ok v ->
            succeed v

        Err msg ->
            Mooi.refuse msg


program : ProgramInfo -> V
program info =
    record
        [ ( "type", fn1 (\t -> hostFunction (Result.map Shape.encode (info.resolve t))) )
        , ( "op"
          , pure1
                (\key ->
                    case info.op (text key) of
                        Just entry ->
                            record
                                [ ( "params", List (List.map (\( name, shape ) -> record [ ( "name", Str name ), ( "shape", Shape.encode shape ) ]) entry.params) )
                                , ( "result", Shape.encode entry.result )
                                , ( "body", entry.body )
                                ]

                        Nothing ->
                            Null
                )
          )
        , ( "params"
          , fn1
                (\name ->
                    case info.params (text name) of
                        Just shapes ->
                            hostFunction (Result.map (\list -> List (List.map Shape.encode list)) shapes)

                        Nothing ->
                            succeed Null
                )
          )
        ]


{-| What Mooi cannot say itself: the domain, the program, the builtin
operators, and environments (a name bound makes a new environment).
-}
host : ProgramInfo -> Dict String V
host info =
    Dict.union
        (Dict.fromList
            [ ( "D", domain )
            , ( "P", program info )
            , ( "R", Shape.encode Shape.Real )
            , ( "empty", Rec Dict.empty )
            , ( "bind"
              , pure3
                    (\env name v ->
                        case env of
                            Rec bound ->
                                Rec (Dict.insert (text name) v bound)

                            _ ->
                                env
                    )
              )
            , ( "bindAll"
              , pure3
                    (\env names values ->
                        case ( env, names, values ) of
                            ( Rec bound, List ns, List vs ) ->
                                Rec (List.foldl (\( n, v ) so -> Dict.insert (text n) v so) bound (List.map2 Tuple.pair ns (vs ++ List.repeat (List.length ns) Null)))

                            _ ->
                                env
                    )
              )
            , ( "bound"
              , pure2
                    (\env name ->
                        case env of
                            Rec bound ->
                                Bool (Dict.member (text name) bound)

                            _ ->
                                Bool False
                    )
              )
            , ( "get"
              , pure2
                    (\env name ->
                        case env of
                            Rec bound ->
                                Maybe.withDefault Null (Dict.get (text name) bound)

                            _ ->
                                Null
                    )
              )
            , ( "primed", pure1 (\name -> Bool (String.endsWith "'" (text name))) )
            , ( "builtin", pure1 (\op -> Bool (Dict.member (text op) binOps || Dict.member (text op) unOps)) )
            , ( "prim", fn2 prim )
            ]
        )
        Mooi.Prelude.prelude



-- NILE'S MEANING, bound to a program


type alias Semantics =
    Mooi.Program Staging


{-| values.mooi and nile.mooi, with this program's host.
-}
load : { values : String, nile : String } -> ProgramInfo -> Result String Semantics
load sources info =
    Mooi.load (sources.values ++ "\n" ++ sources.nile) (host info)


call : Semantics -> String -> List V -> M Staging V
call semantics name args =
    Mooi.global semantics name |> andThen (\f -> Mooi.call f args)


environment : List ( String, V ) -> V
environment bindings =
    Rec (Dict.fromList bindings)


streamValue : Stream -> Bool -> V
streamValue stream flush =
    record [ ( "input", Shape.encode stream.input ), ( "output", Shape.encode stream.output ), ( "flush", Bool flush ) ]


member : String -> V -> M Staging V
member name v =
    case v of
        Rec has ->
            succeed (Maybe.withDefault Null (Dict.get name has))

        _ ->
            Mooi.broken ("the semantics gave no '" ++ name ++ "'")


items : V -> M Staging (List V)
items v =
    case v of
        List values ->
            succeed values

        _ ->
            Mooi.broken "the semantics gave something that is not a list"


decoded : Result String a -> Result Error a
decoded =
    Result.mapError Broken


{-| A kernel, staged: the residue of running its meaning on symbolic
scalars. A ⇒ in it is still a statement (a family's member).
-}
stageKernel : Semantics -> { kernel : V, name : String, params : List ParamGroup, stream : Stream } -> Maybe Ir.Access -> Result Error Ir.Kernel
stageKernel semantics context access =
    let
        ( params, paramWidth ) =
            Shape.paramEnv context.params (\shape at -> Shape.fromSlots shape "param" at)

        staged =
            call semantics "kernel" [ context.kernel, environment params, streamValue context.stream False ]
                |> andThen
                    (\sem ->
                        member "initial" sem
                            |> andThen items
                            |> andThen
                                (\initial ->
                                    member "prologue" sem
                                        |> andThen (\f -> recording (Mooi.apply f Null))
                                        |> andThen
                                            (\prologue ->
                                                member "step" sem
                                                    |> andThen (\f -> recording (Mooi.apply f (Shape.fromSlots context.stream.input "input" 0)))
                                                    |> andThen
                                                        (\body ->
                                                            member "flush" sem
                                                                |> andThen (\f -> recording (Mooi.apply f Null))
                                                                |> Mooi.map (\flush -> { initial = initial, prologue = prologue, body = body, flush = flush })
                                                        )
                                            )
                                )
                    )
    in
    run staged
        |> Result.andThen
            (\parts ->
                decoded
                    (Result.map4
                        (\initial prologue body flush ->
                            { name = context.name
                            , paramWidth = paramWidth
                            , inputWidth = Shape.width context.stream.input
                            , outputWidth = Shape.width context.stream.output
                            , stateInit = initial
                            , prologue = prologue
                            , body = body
                            , flush = flush
                            , access = access
                            }
                        )
                        (List.foldr (\x rest -> Result.map2 (::) (Ir.decodeExpr x) rest) (Ok []) parts.initial)
                        (Ir.decodeStmts parts.prologue)
                        (Ir.decodeStmts parts.body)
                        (Ir.decodeStmts parts.flush)
                    )
            )


{-| A generator's prologue, for the frame interpreter (Umgeni.Substitute):
its parameters are the frame's slots after the tag.
-}
stageGenerator : Semantics -> { prologue : V, name : String, params : List ParamGroup, stream : Stream } -> Result Error { name : String, paramWidth : Int, body : List Ir.Stmt }
stageGenerator semantics context =
    let
        ( params, paramWidth ) =
            Shape.paramEnv context.params (\shape at -> Shape.fromSlots shape "input" (1 + at))
    in
    run (recording (call semantics "execs" [ streamValue context.stream True, context.prologue, environment params ]))
        |> Result.andThen (\stmts -> decoded (Ir.decodeStmts stmts))
        |> Result.map (\body -> { name = context.name, paramWidth = paramWidth, body = body })


{-| A pure expression (an argument of a pipeline or a template): its value.
-}
stageExpr : Semantics -> V -> V -> Result Error V
stageExpr semantics expr env =
    run (call semantics "expr" [ expr, env ])

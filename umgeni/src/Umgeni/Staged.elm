module Umgeni.Staged exposing (Semantics, Staging, V, fresh, load, run, stageExpr, stageGenerator, stageKernel)

{-| Nile's meaning read with symbols: the compiler's front end.

The equations (nile.mooi) ask a domain what a number is and what it is to
emit one (Umgeni.Meaning). Here a number is a description of how to work
one out, and to emit is to write down that something is to be emitted. So
running the equations over a kernel does not run the kernel. It leaves the
kernel's code behind.

An example. For this Nile,

    Scale (k : Real) : Point >> Point
        ∀ (x, y)
            >> (x × k, y × k)

the equations ask this domain for the token's two numbers and are told
`input{index: 0}` and `input{index: 1}`; for the parameter, `param{index: 0}`;
for each product, a `bin{op: "mul", …}`. Then they ask it to emit, and it
records

    emit{values: [bin{op: "mul", a: input{index: 0}, b: param{index: 0}}, …]}

All of that is mooi's data, since it passes through the equations'
hands. When they have finished, what was recorded is read into the IR's
own types (Umgeni.Ir.Read):

    Emit [ Bin "mul" (Input 0) (Param 0), Bin "mul" (Input 1) (Param 0) ]

That is the kernel's body.

-}

import Dict
import Mooi exposing (Error(..), M, Value(..), andThen, succeed)
import Mooi.Data as Data exposing (node)
import Set exposing (Set)
import Umgeni.Ir as Ir
import Umgeni.Ir.Read as Read
import Umgeni.Meaning as Meaning exposing (Domain, ProgramInfo, andMap)
import Umgeni.Results as Results
import Umgeni.Shape as Shape exposing (ParamGroup, Stream)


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



-- THE DOMAIN


push : V -> M Staging ()
push stmt st =
    case st.host of
        Staging s ->
            Ok ( (), { st | host = Staging { s | block = stmt :: s.block } } )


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


local : String -> V
local name =
    node "local" [ ( "name", Str name ) ]


{-| A scalar is an expression. A number is a constant, an operation is a
node over its operands' expressions, and a choice is a `select`. What is
done (a value shared, a local assigned, a branch taken, a token emitted)
is written down as a statement.
-}
domain : Domain Staging
domain =
    { num = \value -> node "const" [ ( "value", Num value ) ]
    , bin = \op a b -> node "bin" [ ( "op", Str op ), ( "a", a ), ( "b", b ) ]
    , un = \op a -> node "un" [ ( "op", Str op ), ( "a", a ) ]
    , select = \cond then_ else_ -> node "select" [ ( "cond", cond ), ( "then", then_ ), ( "else", else_ ) ]
    , share = \name expr -> declared name expr |> Mooi.map local
    , cell =
        \name initial ->
            declared name initial
                |> Mooi.map
                    (\unique ->
                        { get = succeed (local unique)
                        , set = \expr -> push (node "assign" [ ( "name", Str unique ), ( "expr", expr ) ])
                        }
                    )
    , branch =
        \cond then_ else_ ->
            succeed (\thens elses -> node "if" [ ( "cond", cond ), ( "then", List thens ), ( "else", List elses ) ])
                |> andMap (recording then_)
                |> andMap (recording else_)
                |> andThen push
    , emit = \values -> push (node "emit" [ ( "values", List values ) ])
    , feed = \values -> push (node "feed" [ ( "values", List values ) ])
    , state =
        \index ->
            { get = succeed (node "state" [ ( "index", Num (toFloat index) ) ])
            , set = \expr -> push (node "setState" [ ( "index", Num (toFloat index) ), ( "expr", expr ) ])
            }
    , forward = \stages -> push (node "forward" [ ( "stages", stages ) ])
    }


{-| A local declared, under a name no local of this kernel has yet; the
name it was given is the answer.
-}
declared : String -> V -> M Staging String
declared name expr =
    freshName name
        |> andThen (\unique -> push (node "let" [ ( "name", Str unique ), ( "expr", expr ) ]) |> Mooi.map (\_ -> unique))



-- NILE'S MEANING, bound to a program


type alias Semantics =
    Meaning.Meaning Staging


{-| values.mooi and nile.mooi, read with this domain.
-}
load : { values : String, nile : String } -> ProgramInfo -> Result String Semantics
load sources info =
    Meaning.load sources info domain


decoded : Result String a -> Result Error a
decoded =
    Result.mapError Broken


{-| A kernel, staged: the residue of running its meaning on symbolic
scalars. Its parameters, its state and its token are slots to be read, so
each phase is run once, and what it wrote down is that phase's code. A ⇒
in it is still a statement (a family's member).
-}
stageKernel : Semantics -> { kernel : V, name : String, params : List ParamGroup, stream : Stream, access : Maybe Ir.Access } -> Result Error Ir.Kernel
stageKernel semantics context =
    let
        params =
            Shape.paramEnv context.params (\shape at -> Shape.fromSlots shape "param" at)

        kernel initial prologue body flush =
            { name = context.name
            , paramWidth = Shape.paramWidth context.params
            , inputWidth = Shape.width context.stream.input
            , outputWidth = Shape.width context.stream.output
            , stateInit = initial
            , prologue = prologue
            , body = body
            , flush = flush
            , access = context.access
            }
    in
    run (Meaning.kernel semantics { kernel = context.kernel, params = params, stream = context.stream } |> andThen (recorded context.stream))
        |> Result.andThen
            (\phases ->
                decoded
                    (Result.map4 kernel
                        (Results.traverse Read.expr phases.initial)
                        (Read.stmts phases.prologue)
                        (Read.stmts phases.body)
                        (Read.stmts phases.flush)
                    )
            )


{-| What each phase of a kernel wrote down, still as the equations left
it. The step is given a token that reads the input's slots.
-}
type alias Recorded =
    { initial : List V
    , prologue : List V
    , body : List V
    , flush : List V
    }


recorded : Stream -> Meaning.Kernel Staging -> M Staging Recorded
recorded stream made =
    succeed (Recorded made.initial)
        |> andMap (recording (Mooi.apply made.prologue Null))
        |> andMap (recording (Mooi.apply made.step (Shape.fromSlots stream.input "input" 0)))
        |> andMap (recording (Mooi.apply made.flush Null))


{-| A generator's prologue, for the frame interpreter (Umgeni.Substitute):
its parameters are the frame's slots after the tag.
-}
stageGenerator : Semantics -> { prologue : V, name : String, params : List ParamGroup, stream : Stream } -> Result Error { name : String, paramWidth : Int, body : List Ir.Stmt }
stageGenerator semantics context =
    let
        params =
            Shape.paramEnv context.params (\shape at -> Shape.fromSlots shape "input" (1 + at))

        io =
            Data.record [ ( "input", Shape.encode context.stream.input ), ( "output", Shape.encode context.stream.output ), ( "flush", Bool True ) ]
    in
    run (recording (Meaning.call semantics "execs" [ io, context.prologue, Data.record params ]))
        |> Result.andThen (\stmts -> decoded (Read.stmts stmts))
        |> Result.map (\body -> { name = context.name, paramWidth = Shape.paramWidth context.params, body = body })


{-| A pure expression (an argument of a pipeline or a template): its value.
-}
stageExpr : Semantics -> V -> V -> Result Error V
stageExpr semantics expr env =
    run (Meaning.call semantics "expr" [ expr, env ])

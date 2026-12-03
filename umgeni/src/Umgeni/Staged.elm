module Umgeni.Staged exposing
    ( Semantics
    , Staging
    , Unstaged
    , V
    , fresh
    , load
    , run
    , stageExpr
    , stageGenerator
    , stageKernel
    )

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
import Mooi.Data exposing (node, record)
import Set exposing (Set)
import Umgeni.Ir as Ir
import Umgeni.Ir.Read as Read
import Umgeni.Meaning as Meaning exposing (Cell, Domain, ProgramInfo, andMap)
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
run action =
    Result.map Tuple.first (action fresh)



-- THE DOMAIN


push : V -> M Staging ()
push statement store =
    let
        (Staging staging) =
            store.host
    in
    Ok ( (), { store | host = Staging { staging | block = statement :: staging.block } } )


{-| A name no local of this kernel has yet: a pattern's temporary or a name
declared twice in one scope must not shadow.
-}
freshName : String -> M Staging String
freshName name store =
    let
        (Staging staging) =
            store.host

        unique =
            unused staging.used name
    in
    Ok ( unique, { store | host = Staging { staging | used = Set.insert unique staging.used } } )


{-| The name itself if no local has it; or else the name with a number
after it, the first that makes a name no local has.
-}
unused : Set String -> String -> String
unused used name =
    if Set.member name used then
        numbered used name 1

    else
        name


numbered : Set String -> String -> Int -> String
numbered used name number =
    let
        candidate =
            name ++ "#u" ++ String.fromInt number
    in
    if Set.member candidate used then
        numbered used name (number + 1)

    else
        candidate


{-| The statements an action records, in order; the block being recorded
when it began goes on afterwards as it was.
-}
recording : M Staging a -> M Staging (List V)
recording action store =
    let
        (Staging before) =
            store.host
    in
    action { store | host = Staging { before | block = [] } }
        |> Result.map
            (\( _, after ) ->
                let
                    (Staging ended) =
                        after.host
                in
                ( List.reverse ended.block, { after | host = Staging { ended | block = before.block } } )
            )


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
    , select = \condition then_ else_ -> node "select" [ ( "cond", condition ), ( "then", then_ ), ( "else", else_ ) ]
    , share = \name expr -> declared name expr |> Mooi.map local
    , cell = \name initial -> declared name initial |> Mooi.map assignable
    , branch =
        \condition then_ else_ ->
            succeed (\thens elses -> node "if" [ ( "cond", condition ), ( "then", List thens ), ( "else", List elses ) ])
                |> andMap (recording then_)
                |> andMap (recording else_)
                |> andThen push
    , emit = \values -> push (node "emit" [ ( "values", List values ) ])
    , feed = \values -> push (node "feed" [ ( "values", List values ) ])
    , state = stateSlot
    , forward = \stages -> push (node "forward" [ ( "stages", stages ) ])
    }


{-| A local, by its name, as a variable that can be assigned.
-}
assignable : String -> Cell Staging
assignable name =
    { get = succeed (local name)
    , set = \expr -> push (node "assign" [ ( "name", Str name ), ( "expr", expr ) ])
    }


stateSlot : Int -> Cell Staging
stateSlot index =
    { get = succeed (node "state" [ ( "index", Num (toFloat index) ) ])
    , set = \expr -> push (node "setState" [ ( "index", Num (toFloat index) ), ( "expr", expr ) ])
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


{-| syntax.mooi, values.mooi and nile.mooi, read with this domain.
-}
load : { syntax : String, values : String, nile : String } -> ProgramInfo -> Result String Semantics
load sources info =
    Meaning.load sources info domain


decoded : Result String a -> Result Error a
decoded =
    Result.mapError Broken


{-| A kernel as it comes to be staged: its syntax with the sugar written
out (which only the equations look into), its name, parameters and stream
types, and what its sugar declared.
-}
type alias Unstaged =
    { kernel : V
    , name : String
    , params : List ParamGroup
    , stream : Stream
    , access : Maybe Ir.Access
    }


{-| A kernel, staged: the residue of running its meaning on symbolic
scalars. Its parameters, its state and its token are slots to be read, so
each phase is run once, and what it wrote down is that phase's code. A ⇒
in it is still a statement (a family's member).
-}
stageKernel : Semantics -> Unstaged -> Result Error Ir.Kernel
stageKernel semantics unstaged =
    let
        params =
            Shape.paramEnv unstaged.params (\shape at -> Shape.fromSlots shape "param" at)
    in
    Meaning.kernel semantics { kernel = unstaged.kernel, params = params, stream = unstaged.stream }
        |> andThen (recorded unstaged.stream)
        |> run
        |> Result.andThen (\phases -> decoded (kernelRecorded unstaged phases))


{-| The IR's kernel, read from what its phases wrote down.
-}
kernelRecorded : Unstaged -> Recorded -> Result String Ir.Kernel
kernelRecorded unstaged phases =
    let
        kernel initial prologue body flush =
            { name = unstaged.name
            , paramWidth = Shape.paramWidth unstaged.params
            , inputWidth = Shape.width unstaged.stream.input
            , outputWidth = Shape.width unstaged.stream.output
            , stateInit = initial
            , prologue = prologue
            , body = body
            , flush = flush
            , access = unstaged.access
            }
    in
    Result.map4 kernel
        (Results.traverse Read.expr phases.initial)
        (Read.statements phases.prologue)
        (Read.statements phases.body)
        (Read.statements phases.flush)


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
stageGenerator :
    Semantics
    -> { prologue : V, name : String, params : List ParamGroup, stream : Stream }
    -> Result Error { name : String, paramWidth : Int, body : List Ir.Statement }
stageGenerator semantics generator =
    let
        params =
            Shape.paramEnv generator.params (\shape at -> Shape.fromSlots shape "input" (1 + at))

        streamTypes =
            Meaning.streamTypes generator.stream { flush = True }
    in
    run (recording (Meaning.call semantics "execs" [ streamTypes, generator.prologue, record params ]))
        |> Result.andThen (\statements -> decoded (Read.statements statements))
        |> Result.map (\body -> { name = generator.name, paramWidth = Shape.paramWidth generator.params, body = body })


{-| A pure expression (an argument of a pipeline or a template): its value.
-}
stageExpr : Semantics -> V -> V -> Result Error V
stageExpr semantics expr environment =
    run (Meaning.call semantics "expr" [ environment, expr ])

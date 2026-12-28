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

{-| Nile's meaning read with symbols: running the equations over a kernel leaves its code behind.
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


run : M Staging a -> Result Error a
run action =
    Result.map Tuple.first (action fresh)


push : V -> M Staging ()
push statement store =
    let
        (Staging staging) =
            store.host
    in
    Ok ( (), { store | host = Staging { staging | block = statement :: staging.block } } )


freshName : String -> M Staging String
freshName name store =
    let
        (Staging staging) =
            store.host

        unique =
            unused staging.used name
    in
    Ok ( unique, { store | host = Staging { staging | used = Set.insert unique staging.used } } )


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


{-| The statements an action records, in order, leaving the block being recorded as it was.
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


{-| A local declared under a name no local of this kernel has yet; the answer is the name given it.
-}
declared : String -> V -> M Staging String
declared name expr =
    freshName name
        |> andThen (\unique -> push (node "let" [ ( "name", Str unique ), ( "expr", expr ) ]) |> Mooi.map (\_ -> unique))


type alias Semantics =
    Meaning.Meaning Staging


load : { syntax : String, values : String, nile : String } -> ProgramInfo -> Result String Semantics
load sources info =
    Meaning.load sources info domain


decoded : Result String a -> Result Error a
decoded =
    Result.mapError Broken


type alias Unstaged =
    { kernel : V
    , name : String
    , params : List ParamGroup
    , stream : Stream
    , access : Maybe Ir.Access
    }


{-| A kernel as IR; a ⇒ in it is still a statement.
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


{-| A generator's prologue as IR: its parameters are the frame's slots after the tag.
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


stageExpr : Semantics -> V -> V -> Result Error V
stageExpr semantics expr environment =
    run (Meaning.call semantics "expr" [ environment, expr ])

module Umgeni.Ir.Wire exposing (module_, signatures, types)

{-| The IR as JSON, for a host: the same tree, each node a record that says
what it is under `k`.

    Bin "add" (Input 0) (Const 1)

is written

    { "k": "bin", "op": "add", "a": { "k": "input", "index": 0 }, "b": { "k": "const", "value": 1 } }

-}

import Json.Encode as E
import Umgeni.Ir as Ir exposing (Access(..), ForwardStage(..), Process(..), Run(..), ScalarExpr(..), Stage(..), Statement(..))


module_ : Ir.Module -> E.Value
module_ library =
    E.object
        [ ( "processes", E.list process library.processes )
        , ( "host", E.list hostProcess library.host )
        , ( "signatures", signatures library )
        , ( "types", types library )
        ]


hostProcess : Ir.Host -> E.Value
hostProcess host =
    E.object
        [ ( "name", E.string host.name )
        , ( "paramWidth", E.int host.paramWidth )
        , ( "inputWidth", E.int host.inputWidth )
        , ( "outputWidth", E.int host.outputWidth )
        ]


{-| What a host needs to call each process by its parameters' names.
-}
signatures : Ir.Module -> E.Value
signatures library =
    let
        param { name, width } =
            E.object [ ( "name", E.string name ), ( "width", E.int width ) ]
    in
    E.object (List.map (\signature -> ( signature.name, E.list param signature.params )) library.signatures)


{-| Where each field of each record type is in a token, for a host that
makes tokens of records and records of tokens.
-}
types : Ir.Module -> E.Value
types library =
    let
        field { at, width } =
            E.object [ ( "at", E.int at ), ( "width", E.int width ) ]

        layout { width, fields } =
            E.object
                [ ( "width", E.int width )
                , ( "fields", E.object (List.map (\each -> ( each.path, field each )) fields) )
                ]
    in
    E.object (List.map (\each -> ( each.name, layout each )) library.types)


process : Process -> E.Value
process which =
    case which of
        KernelProcess definition ->
            kernel definition

        PipelineProcess pipeline ->
            node "pipeline"
                [ ( "name", E.string pipeline.name )
                , ( "paramWidth", E.int pipeline.paramWidth )
                , ( "stages", E.list stage pipeline.stages )
                ]

        FusedProcess fused ->
            node "fused"
                [ ( "name", E.string fused.name )
                , ( "paramWidth", E.int fused.paramWidth )
                , ( "runs", E.list run fused.runs )
                ]


run : Run -> E.Value
run which =
    case which of
        Kernels stages ->
            node "kernels" [ ( "stages", E.list fusedStage stages ) ]

        Whole whole ->
            stage whole


fusedStage : Ir.FusedStage -> E.Value
fusedStage fused =
    E.object
        [ ( "name", E.string fused.name )
        , ( "kernel", kernel fused.kernel )
        , ( "args", E.list exprs fused.args )
        ]


kernel : Ir.Kernel -> E.Value
kernel definition =
    node "kernel"
        ([ ( "name", E.string definition.name )
         , ( "paramWidth", E.int definition.paramWidth )
         , ( "inputWidth", E.int definition.inputWidth )
         , ( "outputWidth", E.int definition.outputWidth )
         , ( "stateInit", exprs definition.stateInit )
         , ( "prologue", E.list statement definition.prologue )
         , ( "body", E.list statement definition.body )
         , ( "flush", E.list statement definition.flush )
         ]
            ++ access definition.access
        )


{-| A kernel says how it was written only if it was written with sugar:
one written plainly has no `access` at all.
-}
access : Maybe Access -> List ( String, E.Value )
access declared =
    case declared of
        Nothing ->
            []

        Just (Scan scan) ->
            let
                fields =
                    [ ( "keys", E.list E.int scan.keys ), ( "op", E.string scan.operator ), ( "identity", E.float scan.identity ) ]
            in
            [ ( "access", E.object [ ( "scan", E.object fields ) ] ) ]

        Just (Window key) ->
            let
                fields =
                    [ ( "key", Maybe.withDefault E.null (Maybe.map E.int key) ) ]
            in
            [ ( "access", E.object [ ( "window", E.object fields ) ] ) ]


stage : Stage -> E.Value
stage which =
    case which of
        Named name args ->
            node "stage" [ ( "name", E.string name ), ( "args", E.list exprs args ) ]

        SortBy keys ->
            node "sortBy" [ ( "keyIndexes", E.list E.int keys ) ]

        Identity ->
            node "identity" []

        Reverse ->
            node "reverse" []

        DupCat first second ->
            node "dupCat" [ ( "branches", E.list (E.list stage) [ first, second ] ) ]

        DupZip first second ->
            node "dupZip" [ ( "branches", E.list (E.list stage) [ first, second ] ) ]

        GroupBy keys stable ->
            node "groupBy" [ ( "keyIndexes", E.list E.int keys ), ( "stable", E.bool stable ) ]

        ReduceBy width keys fields ->
            node "reduceBy"
                [ ( "width", E.int width )
                , ( "keyIndexes", E.list E.int keys )
                , ( "fields", E.list reducedField fields )
                ]


reducedField : ( Int, ScalarExpr ) -> E.Value
reducedField ( index, operator ) =
    E.object [ ( "index", E.int index ), ( "op", expr operator ) ]


statement : Statement -> E.Value
statement which =
    case which of
        Let name value ->
            node "let" [ ( "name", E.string name ), ( "expr", expr value ) ]

        Assign name value ->
            node "assign" [ ( "name", E.string name ), ( "expr", expr value ) ]

        If condition then_ else_ ->
            node "if" [ ( "cond", expr condition ), ( "then", E.list statement then_ ), ( "else", E.list statement else_ ) ]

        Emit values ->
            node "emit" [ ( "values", exprs values ) ]

        Feed values ->
            node "feed" [ ( "values", exprs values ) ]

        TailFeed values ->
            node "feed" [ ( "values", exprs values ), ( "tail", E.bool True ) ]

        SetState index value ->
            node "setState" [ ( "index", E.int index ), ( "expr", expr value ) ]

        Forward stages ->
            -- a mid-stream ⇒, which is gone before a kernel is done
            node "forward" [ ( "stages", E.list forwarded stages ) ]


forwarded : ForwardStage -> E.Value
forwarded which =
    case which of
        PassOn ->
            E.null

        Invoke call ->
            E.object [ ( "name", E.string call.name ), ( "args", exprs call.args ) ]


exprs : List ScalarExpr -> E.Value
exprs =
    E.list expr


expr : ScalarExpr -> E.Value
expr which =
    case which of
        Const value ->
            node "const" [ ( "value", E.float value ) ]

        Param index ->
            node "param" [ ( "index", E.int index ) ]

        State index ->
            node "state" [ ( "index", E.int index ) ]

        Input index ->
            node "input" [ ( "index", E.int index ) ]

        Local name ->
            node "local" [ ( "name", E.string name ) ]

        Bin op a b ->
            node "bin" [ ( "op", E.string op ), ( "a", expr a ), ( "b", expr b ) ]

        Un op a ->
            node "un" [ ( "op", E.string op ), ( "a", expr a ) ]

        Select condition then_ else_ ->
            node "select" [ ( "cond", expr condition ), ( "then", expr then_ ), ( "else", expr else_ ) ]


node : String -> List ( String, E.Value ) -> E.Value
node kind fields =
    E.object (( "k", E.string kind ) :: fields)

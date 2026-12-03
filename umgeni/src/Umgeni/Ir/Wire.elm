module Umgeni.Ir.Wire exposing (module_, signatures, types)

{-| The IR as JSON, for a host: the same tree, each node a record that says
what it is under `k`.

    Bin "add" (Input 0) (Const 1)

is written

    { "k": "bin", "op": "add", "a": { "k": "input", "index": 0 }, "b": { "k": "const", "value": 1 } }

-}

import Json.Encode as E
import Umgeni.Ir exposing (Access(..), ForwardStage(..), Kernel, Module, Process(..), Run(..), ScalarExpr(..), Stage(..), Stmt(..))


module_ : Module -> E.Value
module_ m =
    E.object
        [ ( "processes", E.list process m.processes )
        , ( "host"
          , E.list
                (\h -> E.object [ ( "name", E.string h.name ), ( "paramWidth", E.int h.paramWidth ), ( "inputWidth", E.int h.inputWidth ), ( "outputWidth", E.int h.outputWidth ) ])
                m.host
          )
        , ( "signatures", signatures m )
        , ( "types", types m )
        ]


{-| What a host needs to call each process by its parameters' names.
-}
signatures : Module -> E.Value
signatures m =
    let
        param { name, width } =
            E.object [ ( "name", E.string name ), ( "width", E.int width ) ]
    in
    E.object (List.map (\signature -> ( signature.name, E.list param signature.params )) m.signatures)


{-| Where each field of each record type is in a token, for a host that
makes tokens of records and records of tokens.
-}
types : Module -> E.Value
types m =
    let
        field { at, width } =
            E.object [ ( "at", E.int at ), ( "width", E.int width ) ]

        layout { width, fields } =
            E.object
                [ ( "width", E.int width )
                , ( "fields", E.object (List.map (\each -> ( each.path, field each )) fields) )
                ]
    in
    E.object (List.map (\each -> ( each.name, layout each )) m.types)


process : Process -> E.Value
process p =
    case p of
        KernelProcess k ->
            kernel k

        PipelineProcess pipeline ->
            node "pipeline" [ ( "name", E.string pipeline.name ), ( "paramWidth", E.int pipeline.paramWidth ), ( "stages", E.list stage pipeline.stages ) ]

        FusedProcess fused ->
            node "fused" [ ( "name", E.string fused.name ), ( "paramWidth", E.int fused.paramWidth ), ( "runs", E.list run fused.runs ) ]


run : Run -> E.Value
run r =
    case r of
        Kernels stages ->
            node "kernels"
                [ ( "stages"
                  , E.list (\st -> E.object [ ( "name", E.string st.name ), ( "kernel", kernel st.kernel ), ( "args", E.list exprs st.args ) ]) stages
                  )
                ]

        Whole s ->
            stage s


kernel : Kernel -> E.Value
kernel k =
    node "kernel"
        ([ ( "name", E.string k.name )
         , ( "paramWidth", E.int k.paramWidth )
         , ( "inputWidth", E.int k.inputWidth )
         , ( "outputWidth", E.int k.outputWidth )
         , ( "stateInit", exprs k.stateInit )
         , ( "prologue", E.list stmt k.prologue )
         , ( "body", E.list stmt k.body )
         , ( "flush", E.list stmt k.flush )
         ]
            ++ (case k.access of
                    Nothing ->
                        []

                    Just (Scan scan) ->
                        [ ( "access", E.object [ ( "scan", E.object [ ( "key", E.int scan.key ), ( "op", E.string scan.operator ), ( "identity", E.float scan.identity ) ] ) ] ) ]

                    Just (Window key) ->
                        [ ( "access", E.object [ ( "window", E.object [ ( "key", Maybe.withDefault E.null (Maybe.map E.int key) ) ] ) ] ) ]
               )
        )


stage : Stage -> E.Value
stage s =
    case s of
        Named name args ->
            node "stage" [ ( "name", E.string name ), ( "args", E.list exprs args ) ]

        SortBy keys ->
            node "sortBy" [ ( "keyIndexes", E.list E.int keys ) ]

        Identity ->
            node "identity" []

        Reverse ->
            node "reverse" []

        DupCat a b ->
            node "dupCat" [ ( "branches", E.list (E.list stage) [ a, b ] ) ]

        DupZip a b ->
            node "dupZip" [ ( "branches", E.list (E.list stage) [ a, b ] ) ]

        GroupBy keys stable ->
            node "groupBy" [ ( "keyIndexes", E.list E.int keys ), ( "stable", E.bool stable ) ]

        ReduceBy width keys fields ->
            node "reduceBy"
                [ ( "width", E.int width )
                , ( "keyIndexes", E.list E.int keys )
                , ( "fields", E.list (\( index, op ) -> E.object [ ( "index", E.int index ), ( "op", expr op ) ]) fields )
                ]


stmt : Stmt -> E.Value
stmt st =
    case st of
        Let name e ->
            node "let" [ ( "name", E.string name ), ( "expr", expr e ) ]

        Assign name e ->
            node "assign" [ ( "name", E.string name ), ( "expr", expr e ) ]

        If c t f ->
            node "if" [ ( "cond", expr c ), ( "then", E.list stmt t ), ( "else", E.list stmt f ) ]

        Emit values ->
            node "emit" [ ( "values", exprs values ) ]

        Feed values ->
            node "feed" [ ( "values", exprs values ) ]

        TailFeed values ->
            node "feed" [ ( "values", exprs values ), ( "tail", E.bool True ) ]

        SetState index e ->
            node "setState" [ ( "index", E.int index ), ( "expr", expr e ) ]

        Forward stages ->
            -- a mid-stream ⇒, which is gone before a kernel is done
            node "forward"
                [ ( "stages"
                  , E.list
                        (\forwarded ->
                            case forwarded of
                                PassOn ->
                                    E.null

                                Invoke call ->
                                    E.object [ ( "name", E.string call.name ), ( "args", exprs call.args ) ]
                        )
                        stages
                  )
                ]


exprs : List ScalarExpr -> E.Value
exprs =
    E.list expr


expr : ScalarExpr -> E.Value
expr e =
    case e of
        Const value ->
            node "const" [ ( "value", number value ) ]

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

        Select c t f ->
            node "select" [ ( "cond", expr c ), ( "then", expr t ), ( "else", expr f ) ]


node : String -> List ( String, E.Value ) -> E.Value
node k fields =
    E.object (( "k", E.string k ) :: fields)


number : Float -> E.Value
number =
    E.float

module Umgeni.Gpu.Wire exposing (plan)

{-| A plan as JSON, for the JavaScript that runs it on a GPU
(umgeni/src/gpu/plan.ts says what it reads).
-}

import Json.Encode as E
import Umgeni.Gpu.Lower exposing (Over(..), Pass, Plan)
import Umgeni.Gpu.Sink exposing (Access(..), Binding, Role(..))


{-| A plan as the GPU runtime reads it.
-}
plan : Plan -> E.Value
plan p =
    E.object
        [ ( "name", E.string p.name )
        , ( "passes", E.list pass p.passes )
        , ( "inputWidth", E.int p.inputWidth )
        , ( "paramWidth", E.int p.paramWidth )
        , ( "extent", E.list E.int p.extent )
        , ( "cells", E.int p.cells )
        , ( "grids", E.list E.string p.grids )
        , ( "metaBytes", E.int p.metaBytes )
        , ( "workgroupSize", E.int p.workgroupSize )
        ]


pass : Pass -> E.Value
pass p =
    E.object
        [ ( "name", E.string p.name )
        , ( "wgsl", E.string p.wgsl )
        , ( "bindings", E.list binding p.bindings )
        , ( "over"
          , E.string
                (case p.over of
                    Tokens ->
                        "tokens"

                    Segments ->
                        "segments"
                )
          )
        ]


binding : Binding -> E.Value
binding b =
    E.object
        [ ( "name", E.string b.name )
        , ( "role"
          , E.string
                (case b.role of
                    ForMeta ->
                        "meta"

                    ForInput ->
                        "input"

                    ForParams ->
                        "params"

                    ForGrid ->
                        "grid"

                    ForOverflow ->
                        "overflow"

                    ForSink ->
                        "sink"
                )
          )
        , ( "access"
          , E.string
                (case b.access of
                    Uniform ->
                        "uniform"

                    Read ->
                        "read"

                    ReadWrite ->
                        "read_write"
                )
          )
        , ( "type", E.string b.wgslType )
        ]

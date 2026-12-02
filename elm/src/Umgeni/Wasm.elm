module Umgeni.Wasm exposing (Layout, Pipeline, compilePipeline, inWasm)

{-| WebAssembly: a whole fused pipeline as one module. (To be written: this
says only what it will take and give.)
-}

import Umgeni.Ir exposing (Run(..), Stage(..))


{-| Where a module's output and input buffers sit in its memory, and how
wide their tokens are: what a host must know to drive it.
-}
type alias Layout =
    { outBase : Int
    , outWidth : Int
    , inBase : Int
    , inWidth : Int
    , inTokens : Int
    }


type alias Pipeline =
    { bytes : List Int
    , layout : Layout
    }


{-| What is compiled to WebAssembly: runs of kernels with no prologue, and
the stages that work on a whole stream in place.
-}
inWasm : Run -> Bool
inWasm run =
    case run of
        Kernels stages ->
            List.all (\st -> List.isEmpty st.kernel.prologue) stages

        Whole (DupCat _ _) ->
            False

        Whole (DupZip _ _) ->
            False

        Whole _ ->
            True


compilePipeline : List Run -> Int -> Int -> Pipeline
compilePipeline _ inputWidth _ =
    { bytes = [], layout = { outBase = 0, outWidth = 0, inBase = 0, inWidth = inputWidth, inTokens = 0 } }

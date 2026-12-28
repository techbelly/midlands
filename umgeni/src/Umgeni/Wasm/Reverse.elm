module Umgeni.Wasm.Reverse exposing (reverse)

import Umgeni.Wasm.Binary exposing (..)


{-| reverse(base, top, tokenBytes): the first token changed places with the last, and so on.
-}
reverse : Function
reverse =
    let
        low =
            ByName "low"

        high =
            ByName "high"

        offset =
            ByName "offset"

        held =
            ByName "held"
    in
    { params = [ I32, I32, I32 ]
    , results = []
    , locals = [ ( low, I32 ), ( high, I32 ), ( offset, I32 ), ( held, I64 ) ]
    , code =
        [ Seq [ get base, set low, get top, get tokenBytes, i32Sub, set high ]
        , loopWhile [ get low, get high, i32GeU ]
            [ forRange { local = offset, from = i32 0, to = get tokenBytes, step = i32 8 }
                [ Seq [ get low, get offset, i32Add, loadI64 0, set held ]
                , Seq [ get low, get offset, i32Add, get high, get offset, i32Add, loadI64 0, storeI64 0 ]
                , Seq [ get high, get offset, i32Add, get held, storeI64 0 ]
                ]
            , Seq [ get low, get tokenBytes, i32Add, set low, get high, get tokenBytes, i32Sub, set high ]
            ]
        ]
    }


base : Local
base =
    Arg 0


top : Local
top =
    Arg 1


tokenBytes : Local
tokenBytes =
    Arg 2

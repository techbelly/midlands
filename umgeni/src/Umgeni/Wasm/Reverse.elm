module Umgeni.Wasm.Reverse exposing (reverse)

{-| A Reverse, done where the stream lies: a buffer of tokens in memory,
from `base` up to `top`, every token `tokenBytes` bytes.
-}

import Umgeni.Wasm.Binary exposing (..)


{-| reverse(base, top, tokenBytes): the first token changed places with the
last, the second with the last but one, and so on to the middle, eight
bytes at a time.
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
            [ forRange offset
                (i32 0)
                (get tokenBytes)
                (i32 8)
                [ Seq [ get low, get offset, i32Add, loadI64 0, set held ]
                , Seq [ get low, get offset, i32Add, get high, get offset, i32Add, loadI64 0, storeI64 0 ]
                , Seq [ get high, get offset, i32Add, get held, storeI64 0 ]
                ]
            , Seq [ get low, get tokenBytes, i32Add, set low, get high, get tokenBytes, i32Sub, set high ]
            ]
        ]
    }


{-| What reverse is called with: where the buffer starts,
where it ends, and how many bytes a token is.
-}
base : Local
base =
    Arg 0


top : Local
top =
    Arg 1


tokenBytes : Local
tokenBytes =
    Arg 2

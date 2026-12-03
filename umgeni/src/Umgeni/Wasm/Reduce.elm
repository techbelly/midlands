module Umgeni.Wasm.Reduce exposing (Reduction, reduce)

{-| A ReduceBy, done where the stream lies: a buffer of tokens in memory.
It is written by hand, instruction by instruction; nothing in it comes
from Nile but the ReduceBy's operators.

It does to the buffer exactly what the JavaScript runtime does to an array
of tokens, so the two back ends give the same stream to the last bit.

-}

import Umgeni.Ir exposing (ScalarExpr)
import Umgeni.Wasm.Binary exposing (..)
import Umgeni.Wasm.Expression as Expression


{-| A ReduceBy: how wide its tokens are, the fields that are its keys, and
for each field it reduces the operator, over the locals `#ra` (what there
is so far) and `#rb` (the newcomer's).
-}
type alias Reduction =
    { width : Int
    , keys : List Int
    , fields : List ( Int, ScalarExpr )
    }


{-| A ReduceBy over the buffer whose base and top the two globals hold:
neighbours with the same keys made one token (the GroupBy before it put
equal keys side by side). The tokens are read from the bottom of the
buffer and the fewer that are left written back from the bottom, so the
writing never passes the reading. A token whose keys are those of the last
one written is merged into it, each reduced field by its operator; any
other is written after it, whole.
-}
reduce : Reduction -> { base : Int, top : Int } -> Function
reduce reduction buffer =
    let
        tokenSize =
            8 * reduction.width
    in
    { params = []
    , results = []
    , locals =
        [ ( reading, I32 ) -- where the token being read is
        , ( writing, I32 ) -- where the next token written will go
        , ( anyWritten, I32 ) -- whether a token has been written
        , ( same, I32 ) -- whether the token being read has the keys of the last one written
        , ( offset, I32 ) -- how far into a token, when one is written whole
        , ( soFar, F64 ) -- a reduced field of the last token written, for the operator
        , ( newcomer, F64 ) -- and of the token being read
        ]
    , code =
        [ Seq [ globalGet buffer.base, set writing, i32 0, set anyWritten ]
        , forRange reading
            (globalGet buffer.base)
            (globalGet buffer.top)
            (i32 tokenSize)
            [ Seq [ get anyWritten, set same ]
            , Seq (List.map (andSameKey tokenSize) reduction.keys)
            , ifElse [ get same ] (List.map (merge tokenSize) reduction.fields) (writeWhole tokenSize)
            ]
        , Seq [ get writing, globalSet buffer.top ]
        ]
    }


{-| `same` stays set only if this key of the token being read is the last
written token's too.
-}
andSameKey : Int -> Int -> Code
andSameKey tokenSize key =
    Seq [ ifValue I32 [ get same ] [ ofLastWritten tokenSize key, ofTokenRead key, f64Eq ] [ i32 0 ], set same ]


{-| A reduced field of the token being read, merged into the last token
written by the field's operator.
-}
merge : Int -> ( Int, ScalarExpr ) -> Code
merge tokenSize ( field, operator ) =
    Seq
        [ Seq [ ofLastWritten tokenSize field, set soFar, ofTokenRead field, set newcomer ]
        , Seq [ get writing, i32 tokenSize, i32Sub, Expression.number operands operator, storeF64 (8 * field) ]
        ]


{-| An operator reads `#ra` and `#rb`: what there is so far, and the
newcomer's. It reads nothing else.
-}
operands : Expression.Slots
operands =
    let
        nowhere =
            Expression.nowhere

        operand name =
            if name == "#ra" then
                soFar

            else
                newcomer
    in
    { nowhere | local = operand }


{-| The token being read, written after the last one written.
-}
writeWhole : Int -> List Code
writeWhole tokenSize =
    [ forRange offset
        (i32 0)
        (i32 tokenSize)
        (i32 8)
        [ get writing, get offset, i32Add, get reading, get offset, i32Add, loadI64 0, storeI64 0 ]
    , Seq [ get writing, i32 tokenSize, i32Add, set writing, i32 1, set anyWritten ]
    ]


{-| A field of the last token written, and of the token being read.
-}
ofLastWritten : Int -> Int -> Code
ofLastWritten tokenSize field =
    Seq [ get writing, i32 tokenSize, i32Sub, loadF64 (8 * field) ]


ofTokenRead : Int -> Code
ofTokenRead field =
    Seq [ get reading, loadF64 (8 * field) ]



-- LOCALS, which `reduce` declares and says the use of


reading : Local
reading =
    ByName "reading"


writing : Local
writing =
    ByName "writing"


anyWritten : Local
anyWritten =
    ByName "any written"


same : Local
same =
    ByName "same"


soFar : Local
soFar =
    ByName "so far"


offset : Local
offset =
    ByName "offset"


newcomer : Local
newcomer =
    ByName "newcomer"

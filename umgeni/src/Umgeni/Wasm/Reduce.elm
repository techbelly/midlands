module Umgeni.Wasm.Reduce exposing (Reduction, reduce)

import Umgeni.Ir exposing (ScalarExpr)
import Umgeni.Wasm.Binary exposing (..)
import Umgeni.Wasm.Expression as Expression


{-| A ReduceBy; a field's operator is over the locals `#ra` (so far) and `#rb` (the newcomer's).
-}
type alias Reduction =
    { width : Int
    , keys : List Int
    , fields : List ( Int, ScalarExpr )
    }


{-| Neighbours with the same keys made one, in the buffer whose base and top the two globals hold.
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
        [ ( reading, I32 )
        , ( writing, I32 )
        , ( anyWritten, I32 )
        , ( same, I32 )
        , ( offset, I32 )
        , ( soFar, F64 )
        , ( newcomer, F64 )
        ]
    , code =
        [ Seq [ globalGet buffer.base, set writing, i32 0, set anyWritten ]
        , forRange { local = reading, from = globalGet buffer.base, to = globalGet buffer.top, step = i32 tokenSize }
            [ Seq [ get anyWritten, set same ]
            , Seq (List.map (andSameKey tokenSize) reduction.keys)
            , ifElse [ get same ] (List.map (merge tokenSize) reduction.fields) (writeWhole tokenSize)
            ]
        , Seq [ get writing, globalSet buffer.top ]
        ]
    }


andSameKey : Int -> Int -> Code
andSameKey tokenSize key =
    Seq [ ifValue I32 [ get same ] [ ofLastWritten tokenSize key, ofTokenRead key, f64Eq ] [ i32 0 ], set same ]


merge : Int -> ( Int, ScalarExpr ) -> Code
merge tokenSize ( field, operator ) =
    Seq
        [ Seq [ ofLastWritten tokenSize field, set soFar, ofTokenRead field, set newcomer ]
        , Seq [ get writing, i32 tokenSize, i32Sub, Expression.number operands operator, storeF64 (8 * field) ]
        ]


{-| An operator reads `#ra` and `#rb`, what there is so far and the newcomer's, and nothing else.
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


writeWhole : Int -> List Code
writeWhole tokenSize =
    [ forRange { local = offset, from = i32 0, to = i32 tokenSize, step = i32 8 }
        [ get writing, get offset, i32Add, get reading, get offset, i32Add, loadI64 0, storeI64 0 ]
    , Seq [ get writing, i32 tokenSize, i32Add, set writing, i32 1, set anyWritten ]
    ]


ofLastWritten : Int -> Int -> Code
ofLastWritten tokenSize field =
    Seq [ get writing, i32 tokenSize, i32Sub, loadF64 (8 * field) ]


ofTokenRead : Int -> Code
ofTokenRead field =
    Seq [ get reading, loadF64 (8 * field) ]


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

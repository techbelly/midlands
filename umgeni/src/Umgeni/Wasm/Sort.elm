module Umgeni.Wasm.Sort exposing (sort)

import Umgeni.Wasm.Binary exposing (..)


{-| sort(base, top, tokenBytes, keyOffset): by the f64 at keyOffset, equal keys left as they came.
-}
sort : { heap : Int, ensure : Int } -> Function
sort { heap, ensure } =
    { params = [ I32, I32, I32, I32 ]
    , results = []
    , locals =
        [ ( count, I32 )
        , ( keys, I32 )
        , ( order, I32 )
        , ( nextOrder, I32 )
        , ( counts, I32 )
        , ( copy, I32 )
        , ( index, I32 )
        , ( shift, I32 )
        , ( itsCount, I32 )
        , ( value, I32 )
        , ( smaller, I32 )
        , ( token, I32 )
        , ( itsPlace, I32 )
        , ( bits, I64 )
        , ( vary, I64 )
        , ( first, I64 )
        ]
    , code =
        [ Seq [ get top, get base, i32Sub, get tokenBytes, i32DivU, set count ]
        , roomAboveHeap heap ensure
        , keysThatOrder
        , Seq [ get copy, get base, get top, get base, i32Sub, memoryCopy ]
        , forRange { local = shift, from = i32 0, to = i32 64, step = i32 8 } passByOneByte
        , tokensIntoOrder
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


keyOffset : Local
keyOffset =
    Arg 3


roomAboveHeap : Int -> Int -> Code
roomAboveHeap heap ensure =
    Seq
        [ Seq [ globalGet heap, set keys ]
        , Seq [ u64At keys [ get count ], set order ]
        , Seq [ i32At order [ get count ], set nextOrder ]
        , Seq [ i32At nextOrder [ get count ], set counts ]
        , Seq [ get counts, i32 1024, i32Add, set copy ]
        , Seq [ get copy, get top, i32Add, get base, i32Sub, globalGet heap, i32Sub, call ensure ]
        ]


{-| Each token's key, made to order as a whole number does, and the tokens' numbers as they stand.
-}
keysThatOrder : Code
keysThatOrder =
    let
        key =
            [ get base, get index, get tokenBytes, i32Mul, i32Add, get keyOffset, i32Add, loadF64 0 ]

        flipped =
            [ get bits, i64 (negate 1), i64Xor ]

        topBitSet =
            [ get bits, i64 (negate (2 ^ 63)), i64Xor ]
    in
    Seq
        [ Seq [ i64 0, set vary, i64 0, set first ]
        , eachToken
            [ Seq [ Seq key, f64 0, f64Add, i64ReinterpretF64, set bits ]
            , ifValue I64 [ get bits, i64 0, i64LtS ] flipped topBitSet
            , set bits
            , ifThen [ get index, i32Eqz ] [ get bits, set first ]
            , Seq [ get vary, get bits, get first, i64Xor, i64Or, set vary ]
            , Seq [ u64At keys [ get index ], get bits, storeI64 0 ]
            , Seq [ i32At order [ get index ], get index, storeI32 0 ]
            ]
        ]


passByOneByte : List Code
passByOneByte =
    [ block
    , ifThen [ get vary, thisByte, i64Eqz ] [ br 1 ]
    , countEachValue
    , countsToPlaces
    , eachToItsPlace
    , Seq [ get order, get nextOrder, set order, set nextOrder ]
    , end
    ]


countEachValue : Code
countEachValue =
    Seq
        [ Seq [ get counts, i32 0, i32 1024, memoryFill ]
        , eachToken
            [ Seq [ u64At keys [ i32At order [ get index ], loadI32 0 ], countForKey, set itsCount ]
            , Seq [ get itsCount, get itsCount, loadI32 0, i32 1, i32Add, storeI32 0 ]
            ]
        ]


{-| For each value of the byte, how many keys have a smaller: where the first key with it goes.
-}
countsToPlaces : Code
countsToPlaces =
    Seq
        [ Seq [ i32 0, set smaller ]
        , forRange { local = value, from = i32 0, to = i32 256, step = i32 1 }
            [ Seq [ i32At counts [ get value ], tee itsCount, loadI32 0 ]
            , Seq [ get itsCount, get smaller, storeI32 0 ]
            , Seq [ get smaller, i32Add, set smaller ]
            ]
        ]


{-| Each token's number to its place in the other list, in the order they stand in this one.
-}
eachToItsPlace : Code
eachToItsPlace =
    eachToken
        [ Seq [ i32At order [ get index ], loadI32 0, set token ]
        , Seq [ u64At keys [ get token ], countForKey, set itsPlace ]
        , Seq [ i32At nextOrder [ get itsPlace, loadI32 0 ], get token, storeI32 0 ]
        , Seq [ get itsPlace, get itsPlace, loadI32 0, i32 1, i32Add, storeI32 0 ]
        ]


tokensIntoOrder : Code
tokensIntoOrder =
    eachToken
        [ Seq [ get base, get index, get tokenBytes, i32Mul, i32Add ]
        , Seq [ get copy, i32At order [ get index ], loadI32 0, get tokenBytes, i32Mul, i32Add ]
        , Seq [ get tokenBytes, memoryCopy ]
        ]


eachToken : List Code -> Code
eachToken =
    forRange { local = index, from = i32 0, to = get count, step = i32 1 }


{-| Of the i64 on the stack, the byte this pass goes by.
-}
thisByte : Code
thisByte =
    Seq [ get shift, i64ExtendI32U, i64ShrU, i64 0xFF, i64And ]


{-| Of the key whose address is on the stack, where the count for its byte is.
-}
countForKey : Code
countForKey =
    Seq [ loadI64 0, thisByte, i32WrapI64, shiftLeft 2, get counts, i32Add ]


u64At : Local -> List Code -> Code
u64At list item =
    Seq [ get list, Seq item, shiftLeft 3, i32Add ]


i32At : Local -> List Code -> Code
i32At list item =
    Seq [ get list, Seq item, shiftLeft 2, i32Add ]


count : Local
count =
    ByName "count"


keys : Local
keys =
    ByName "keys"


order : Local
order =
    ByName "order"


nextOrder : Local
nextOrder =
    ByName "next order"


counts : Local
counts =
    ByName "counts"


copy : Local
copy =
    ByName "copy"


index : Local
index =
    ByName "index"


shift : Local
shift =
    ByName "shift"


itsCount : Local
itsCount =
    ByName "its count"


value : Local
value =
    ByName "value"


smaller : Local
smaller =
    ByName "smaller"


token : Local
token =
    ByName "token"


itsPlace : Local
itsPlace =
    ByName "its place"


bits : Local
bits =
    ByName "bits"


vary : Local
vary =
    ByName "vary"


first : Local
first =
    ByName "first"

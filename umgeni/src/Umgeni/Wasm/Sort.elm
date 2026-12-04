module Umgeni.Wasm.Sort exposing (sort)

{-| A SortBy or a GroupBy, done where the stream lies: a buffer of tokens
in memory, from `base` up to `top`, every token `tokenBytes` bytes. It is
written by hand, instruction by instruction; nothing in it comes from Nile.

It leaves the buffer in exactly the order the JavaScript runtime leaves an
array of tokens, so the two back ends give the same stream to the last bit.

-}

import Umgeni.Wasm.Binary exposing (..)



-- SORT


{-| sort(base, top, tokenBytes, keyOffset): the tokens put in order of the
f64 at `keyOffset`, those with equal keys staying in the order they came.

It is a radix sort. A key's 64 bits are first made to order as whole
numbers do (-0 counted as 0; a negative number's bits flipped, a positive
one's top bit set). Then eight passes, one for each byte of the key from
the low end: count the keys with each value of the byte, and from the
counts know where each goes. The passes move the tokens' numbers about,
not the tokens, which are copied into place once at the end. A byte in
which no two keys differ is skipped.

What it needs for the while (the keys, two lists of numbers, the counts, a
copy of the tokens) it takes above the heap, growing memory if it must
(`ensure`), and gives back by returning.

-}
sort : { heap : Int, ensure : Int } -> Function
sort { heap, ensure } =
    { params = [ I32, I32, I32, I32 ]
    , results = []
    , locals =
        [ ( count, I32 ) -- how many tokens there are
        , ( keys, I32 ) -- where their keys are
        , ( order, I32 ) -- where the list of the tokens' numbers is, in the order so far
        , ( nextOrder, I32 ) -- where the list is that the pass in hand is filling
        , ( counts, I32 ) -- where the 256 counts are
        , ( copy, I32 ) -- where the copy of the tokens is
        , ( index, I32 ) -- the token in hand
        , ( shift, I32 ) -- the pass in hand: how many bits up the keys its byte is
        , ( itsCount, I32 ) -- where the count is for the key or the value in hand
        , ( value, I32 ) -- a value of the byte, when the counts are made places
        , ( smaller, I32 ) -- how many keys have a smaller value
        , ( token, I32 ) -- the number of the token being placed
        , ( itsPlace, I32 ) -- where its place in the next list is kept
        , ( bits, I64 ) -- the key being made
        , ( vary, I64 ) -- the bits in which any two keys differ
        , ( first, I64 ) -- the first token's key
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


{-| What sort is called with: where the buffer starts, where it ends, how
many bytes a token is, and how far into a token its key is, in bytes.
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


keyOffset : Local
keyOffset =
    Arg 3


{-| Room above the heap: a u64 key for each token, the two lists of the
tokens' numbers (an i32 each), 256 counts (an i32 each), and a copy of the
tokens.
-}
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


{-| Each token's key, made to order as a whole number does, and the tokens'
numbers as they stand. `vary` gathers the bits in which any two keys
differ.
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


{-| One pass, by the byte of the keys that is `shift` bits up: the tokens'
numbers from `order` into `nextOrder` by that byte, and the two lists
changed over. Nothing, if no two keys differ in the byte.
-}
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


{-| How many keys have each value of the byte.
-}
countEachValue : Code
countEachValue =
    Seq
        [ Seq [ get counts, i32 0, i32 1024, memoryFill ]
        , eachToken
            [ Seq [ u64At keys [ i32At order [ get index ], loadI32 0 ], countForKey, set itsCount ]
            , Seq [ get itsCount, get itsCount, loadI32 0, i32 1, i32Add, storeI32 0 ]
            ]
        ]


{-| So, for each value, how many keys have a smaller: where the first key
with that value goes. Each count gives way to the sum of those before it.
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


{-| Each token's number to its place in the other list, in the order they
stand in this one: equal keys keep their order.
-}
eachToItsPlace : Code
eachToItsPlace =
    eachToken
        [ Seq [ i32At order [ get index ], loadI32 0, set token ]
        , Seq [ u64At keys [ get token ], countForKey, set itsPlace ]
        , Seq [ i32At nextOrder [ get itsPlace, loadI32 0 ], get token, storeI32 0 ]
        , Seq [ get itsPlace, get itsPlace, loadI32 0, i32 1, i32Add, storeI32 0 ]
        ]


{-| The tokens themselves, each from the copy to where it now belongs.
-}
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


{-| Of the key whose address is on the stack, where the count for its byte
is.
-}
countForKey : Code
countForKey =
    Seq [ loadI64 0, thisByte, i32WrapI64, shiftLeft 2, get counts, i32Add ]


{-| Where an item of a list of u64s is, and of a list of i32s.
-}
u64At : Local -> List Code -> Code
u64At list item =
    Seq [ get list, Seq item, shiftLeft 3, i32Add ]


i32At : Local -> List Code -> Code
i32At list item =
    Seq [ get list, Seq item, shiftLeft 2, i32Add ]



-- LOCALS, which `sort` declares and says the use of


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

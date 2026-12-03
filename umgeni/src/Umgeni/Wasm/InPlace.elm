module Umgeni.Wasm.InPlace exposing (Reduction, reduce, reverse, sort)

{-| The stages that need the whole stream, each done where the stream
lies: a buffer of tokens in memory, from `base` up to `top`, every token
`tokenBytes` bytes. These three functions are written by hand, instruction
by instruction; nothing in them comes from Nile but a ReduceBy's operators.

Each does to the buffer exactly what the JavaScript runtime does to an
array of tokens, so the two back ends give the same stream to the last
bit.

-}

import Umgeni.Ir exposing (ScalarExpr)
import Umgeni.Wasm.Binary exposing (..)
import Umgeni.Wasm.Expression as Expression


{-| What sort and reverse are called with first: where the buffer starts,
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
        , ( spare, I32 ) -- these two are lent to each piece of a pass in its turn
        , ( otherSpare, I32 )
        , ( bits, I64 ) -- the key being made
        , ( vary, I64 ) -- the bits in which any two keys differ
        , ( first, I64 ) -- the first token's key
        ]
    , code =
        [ Seq [ get top, get base, i32Sub, get tokenBytes, i32DivU, set count ]
        , roomAboveHeap heap ensure
        , keysThatOrder
        , Seq [ get copy, get base, get top, get base, i32Sub, memoryCopy ]
        , forRange shift (i32 0) (i32 64) (i32 8) passByOneByte
        , tokensIntoOrder
        ]
    }


{-| sort's fourth parameter: how far into a token its key is, in bytes.
-}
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

Each of a pass's three pieces wants a local or two for a moment. They do
not have their own: each in its turn is lent the function's two spare
ones, under the names it uses them by. The second is lent the tokens'
counter as well, which is free between one loop over the tokens and the
next.

-}
passByOneByte : List Code
passByOneByte =
    [ block
    , ifThen [ get vary, thisByte, i64Eqz ] [ br 1 ]
    , countEachValue { itsCount = spare }
    , countsToPlaces { value = spare, smaller = otherSpare, itsCount = index }
    , eachToItsPlace { token = spare, itsPlace = otherSpare }
    , Seq [ get order, get nextOrder, set order, set nextOrder ]
    , end
    ]


{-| How many keys have each value of the byte.
-}
countEachValue : { itsCount : Local } -> Code
countEachValue { itsCount } =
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
countsToPlaces : { value : Local, smaller : Local, itsCount : Local } -> Code
countsToPlaces { value, smaller, itsCount } =
    Seq
        [ Seq [ i32 0, set smaller ]
        , forRange value
            (i32 0)
            (i32 256)
            (i32 1)
            [ Seq [ i32At counts [ get value ], tee itsCount, loadI32 0 ]
            , Seq [ get itsCount, get smaller, storeI32 0 ]
            , Seq [ get smaller, i32Add, set smaller ]
            ]
        ]


{-| Each token's number to its place in the other list, in the order they
stand in this one: equal keys keep their order.
-}
eachToItsPlace : { token : Local, itsPlace : Local } -> Code
eachToItsPlace { token, itsPlace } =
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
    forRange index (i32 0) (get count) (i32 1)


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



-- sort's locals, which `sort` declares and says the use of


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


spare : Local
spare =
    ByName "spare"


otherSpare : Local
otherSpare =
    ByName "other spare"


bits : Local
bits =
    ByName "bits"


vary : Local
vary =
    ByName "vary"


first : Local
first =
    ByName "first"



-- REVERSE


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


{-| How far into a token, in bytes: reverse and reduce each go along a
token with it, eight bytes at a time.
-}
offset : Local
offset =
    ByName "offset"



-- REDUCE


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
        , ( offset, I32 )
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



-- reduce's locals, which `reduce` declares and says the use of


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


newcomer : Local
newcomer =
    ByName "newcomer"

module Umgeni.Wasm.InPlace exposing (Reduction, reduce, reverse, sort)

{-| The stages that need the whole stream, each done where the stream
lies: a buffer of tokens in memory, from `base` up to `top`, every token
`wb` bytes. These three functions are written by hand, instruction by
instruction; nothing in them comes from Nile but a ReduceBy's operators.

Each does to the buffer exactly what the JavaScript runtime does to an
array of tokens, so the two back ends give the same stream to the last
bit.

-}

import Umgeni.Ir exposing (ScalarExpr)
import Umgeni.Wasm.Binary exposing (..)
import Umgeni.Wasm.Expression as Expression


{-| sort(base, top, wb, keyOff): the tokens put in order of the f64 at
`keyOff`, those with equal keys staying in the order they came.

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
    let
        ( base, top ) =
            ( Arg 0, Arg 1 )

        ( wb, keyOff ) =
            ( Arg 2, Arg 3 )

        ( n, keys, copy ) =
            ( ByName "n", ByName "keys", ByName "copy" )

        ( idxA, idxB, counts ) =
            ( ByName "idxA", ByName "idxB", ByName "counts" )

        ( i, d ) =
            ( ByName "i", ByName "d" )

        ( c, t ) =
            ( ByName "c", ByName "t" )

        ( bits, vary, first ) =
            ( ByName "bits", ByName "vary", ByName "first" )

        -- where item `index` of a list is, each item two to the `shift` bytes
        at list index shift =
            Seq [ get list, Seq index, shiftLeft shift, i32Add ]

        -- of the key at the address on the stack, the byte this pass goes by
        digit =
            Seq [ loadI64 0, get d, i64ExtendI32U, i64ShrU, i64 0xFF, i64And, i32WrapI64 ]

        each =
            forRange i (i32 0) (get n) (i32 1)
    in
    { params = [ I32, I32, I32, I32 ]
    , results = []
    , locals =
        [ ( n, I32 ), ( keys, I32 ), ( idxA, I32 ), ( idxB, I32 ), ( counts, I32 ), ( copy, I32 ) ]
            ++ [ ( i, I32 ), ( d, I32 ), ( c, I32 ), ( t, I32 ), ( bits, I64 ), ( vary, I64 ), ( first, I64 ) ]
    , code =
        [ Seq [ get top, get base, i32Sub, get wb, i32DivU, set n ]

        -- room above the heap: keys u64[n], idxA i32[n], idxB i32[n], counts i32[256], a copy of the tokens
        , Seq [ globalGet heap, set keys ]
        , Seq [ at keys [ get n ] 3, set idxA ]
        , Seq [ at idxA [ get n ] 2, set idxB ]
        , Seq [ at idxB [ get n ] 2, set counts ]
        , Seq [ get counts, i32 1024, i32Add, set copy ]
        , Seq [ get copy, get top, i32Add, get base, i32Sub, globalGet heap, i32Sub, call ensure ]

        -- each token's key, made to order as a whole number, and its own number;
        -- `vary` gathers the bits in which any two keys differ
        , Seq [ i64 0, set vary, i64 0, set first ]
        , each
            [ Seq [ get base, get i, get wb, i32Mul, i32Add, get keyOff, i32Add, loadF64 0, f64 0, f64Add, i64ReinterpretF64, set bits ]
            , ifValue I64 [ get bits, i64 0, i64LtS ] [ get bits, i64 (negate 1), i64Xor ] [ get bits, i64 (negate (2 ^ 63)), i64Xor ]
            , set bits
            , ifThen [ get i, i32Eqz ] [ get bits, set first ]
            , Seq [ get vary, get bits, get first, i64Xor, i64Or, set vary ]
            , Seq [ at keys [ get i ] 3, get bits, storeI64 0 ]
            , Seq [ at idxA [ get i ] 2, get i, storeI32 0 ]
            ]
        , Seq [ get copy, get base, get top, get base, i32Sub, memoryCopy ]

        -- eight passes, the low byte first
        , forRange d
            (i32 0)
            (i32 64)
            (i32 8)
            [ block
            , ifThen [ get vary, get d, i64ExtendI32U, i64ShrU, i64 0xFF, i64And, i64Eqz ] [ br 1 ]

            -- how many keys have each value of the byte
            , Seq [ get counts, i32 0, i32 1024, memoryFill ]
            , each
                [ Seq [ at keys [ at idxA [ get i ] 2, loadI32 0 ] 3, digit, shiftLeft 2, get counts, i32Add, set c ]
                , Seq [ get c, get c, loadI32 0, i32 1, i32Add, storeI32 0 ]
                ]

            -- so, for each value, how many keys have a smaller: where its first goes
            , Seq [ i32 0, set t ]
            , forRange c
                (i32 0)
                (i32 256)
                (i32 1)
                [ Seq [ at counts [ get c ] 2, tee i, loadI32 0, get i, get t, storeI32 0, get t, i32Add, set t ] ]

            -- each to its place, in the order they stand: equal keys keep their order
            , each
                [ Seq [ at idxA [ get i ] 2, loadI32 0, set c ]
                , Seq [ at keys [ get c ] 3, digit, shiftLeft 2, get counts, i32Add, set t ]
                , Seq [ at idxB [ get t, loadI32 0 ] 2, get c, storeI32 0 ]
                , Seq [ get t, get t, loadI32 0, i32 1, i32Add, storeI32 0 ]
                ]
            , Seq [ get idxA, get idxB, set idxA, set idxB ]
            , end
            ]

        -- the tokens themselves, each from the copy to where it now belongs
        , each
            [ Seq [ get base, get i, get wb, i32Mul, i32Add ]
            , Seq [ get copy, at idxA [ get i ] 2, loadI32 0, get wb, i32Mul, i32Add ]
            , Seq [ get wb, memoryCopy ]
            ]
        ]
    }


{-| reverse(base, top, wb): the first token changed places with the last,
the second with the last but one, and so on to the middle, eight bytes at
a time.
-}
reverse : Function
reverse =
    let
        ( base, top, wb ) =
            ( Arg 0, Arg 1, Arg 2 )

        ( a, b ) =
            ( ByName "a", ByName "b" )

        ( k, t ) =
            ( ByName "k", ByName "t" )
    in
    { params = [ I32, I32, I32 ]
    , results = []
    , locals = [ ( a, I32 ), ( b, I32 ), ( k, I32 ), ( t, I64 ) ]
    , code =
        [ Seq [ get base, set a, get top, get wb, i32Sub, set b ]
        , loopWhile [ get a, get b, i32GeU ]
            [ forRange k
                (i32 0)
                (get wb)
                (i32 8)
                [ Seq [ get a, get k, i32Add, loadI64 0, set t ]
                , Seq [ get a, get k, i32Add, get b, get k, i32Add, loadI64 0, storeI64 0 ]
                , Seq [ get b, get k, i32Add, get t, storeI64 0 ]
                ]
            , Seq [ get a, get wb, i32Add, set a, get b, get wb, i32Sub, set b ]
            ]
        ]
    }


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
reduce { width, keys, fields } { base, top } =
    let
        wb =
            8 * width

        ( rd, wr, k ) =
            ( ByName "rd", ByName "wr", ByName "k" )

        ( has, same ) =
            ( ByName "has", ByName "same" )

        ( ra, rb ) =
            ( ByName "ra", ByName "rb" )

        slots =
            { param = Expression.nowhere.param
            , state = Expression.nowhere.state
            , input = Expression.nowhere.input
            , local =
                \name ->
                    if name == "#ra" then
                        ra

                    else
                        rb
            }

        -- a number of the token last written
        written offset =
            Seq [ get wr, i32 wb, i32Sub, loadF64 offset ]

        sameKey key =
            Seq [ ifValue I32 [ get same ] [ written (8 * key), get rd, loadF64 (8 * key), f64Eq ] [ i32 0 ], set same ]

        merge ( field, operator ) =
            Seq
                [ Seq [ written (8 * field), set ra, get rd, loadF64 (8 * field), set rb ]
                , Seq [ get wr, i32 wb, i32Sub, Expression.number slots operator, storeF64 (8 * field) ]
                ]
    in
    { params = []
    , results = []
    , locals = [ ( rd, I32 ), ( wr, I32 ), ( has, I32 ), ( same, I32 ), ( k, I32 ), ( ra, F64 ), ( rb, F64 ) ]
    , code =
        [ Seq [ globalGet base, set wr, i32 0, set has ]
        , forRange rd
            (globalGet base)
            (globalGet top)
            (i32 wb)
            [ -- same: a token has been written, and every key is its key
              Seq [ get has, set same ]
            , Seq (List.map sameKey keys)
            , ifElse [ get same ]
                (List.map merge fields)
                [ forRange k (i32 0) (i32 wb) (i32 8) [ get wr, get k, i32Add, get rd, get k, i32Add, loadI64 0, storeI64 0 ]
                , Seq [ get wr, i32 wb, i32Add, set wr, i32 1, set has ]
                ]
            ]
        , Seq [ get wr, globalSet top ]
        ]
    }

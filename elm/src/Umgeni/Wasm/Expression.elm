module Umgeni.Wasm.Expression exposing (Slots, nowhere, number, truth)

{-| Scalar expressions as WebAssembly. An expression leaves its value on
the stack: an f64 where a number is wanted, and an i32 that is 1 or 0
where a truth value is (the condition of an `if`, of a select).
-}

import Umgeni.Ir exposing (ScalarExpr(..))
import Umgeni.Scalar as Scalar exposing (Class(..))
import Umgeni.Wasm.Binary as Binary exposing (Code(..))


{-| What reads each kind of slot, where the expression stands, and which
local a name is.
-}
type alias Slots =
    { param : Int -> Code
    , state : Int -> Code
    , input : Int -> Code
    , local : String -> Binary.Local
    }


{-| Where there are no slots to read. (IR that elaboration made reads none
there; code that did would stop the module.)
-}
nowhere : Slots
nowhere =
    { param = \_ -> Binary.unreachable
    , state = \_ -> Binary.unreachable
    , input = \_ -> Binary.unreachable
    , local = Binary.ByName
    }


{-| The expression's value, as an f64.
-}
number : Slots -> ScalarExpr -> Code
number slots e =
    case e of
        Const value ->
            Binary.f64 value

        Param index ->
            slots.param index

        State index ->
            slots.state index

        Input index ->
            slots.input index

        Local name ->
            Binary.get (slots.local name)

        Bin op a b ->
            let
                is =
                    Scalar.binary op
            in
            if is.class == Arith then
                Seq [ number slots a, number slots b, Bytes [ is.wasm ] ]

            else
                Seq [ truth slots e, Binary.f64ConvertI32U ]

        Un op a ->
            let
                is =
                    Scalar.unary op
            in
            if is.class == Logic then
                Seq [ truth slots e, Binary.f64ConvertI32U ]

            else
                Seq [ number slots a, Bytes [ is.wasm ] ]

        Select cond then_ else_ ->
            Seq [ number slots then_, number slots else_, truth slots cond, Binary.select ]


{-| Whether the expression holds, as an i32. A number holds if it is not 0.
-}
truth : Slots -> ScalarExpr -> Code
truth slots e =
    let
        ofNumber () =
            Seq [ number slots e, Binary.f64 0, Binary.f64Ne ]
    in
    case e of
        Bin op a b ->
            let
                is =
                    Scalar.binary op
            in
            case is.class of
                Compare ->
                    Seq [ number slots a, number slots b, Bytes [ is.wasm ] ]

                Logic ->
                    Seq [ truth slots a, truth slots b, Bytes [ is.wasm ] ]

                _ ->
                    ofNumber ()

        Un op a ->
            let
                is =
                    Scalar.unary op
            in
            if is.class == Logic then
                Seq [ truth slots a, Bytes [ is.wasm ] ]

            else
                ofNumber ()

        _ ->
            ofNumber ()

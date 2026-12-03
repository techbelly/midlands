module Umgeni.Scalar exposing (Class(..), Op, binary, unary)

{-| The scalar operators, said once: what each does to numbers, how a
C-like language spells it, and its WebAssembly opcode. Folding, the IR
run as it stands and every code generator read this table.

A truth value is 1 or 0 where a number is wanted, and anything but 0 is
true.

-}


type Class
    = Arith -- numbers to a number
    | Compare -- numbers to a truth value
    | Logic -- truth values to a truth value
    | Function -- a number to a number, written as a call


type alias Op f =
    { class : Class
    , symbol : String -- as C-like languages write it: an infix or prefix sign, or a function's name
    , apply : f
    , wasm : Int
    }


binary : String -> Op (Float -> Float -> Float)
binary name =
    case name of
        "add" ->
            Op Arith "+" (+) 0xA0

        "sub" ->
            Op Arith "-" (-) 0xA1

        "mul" ->
            Op Arith "*" (*) 0xA2

        "div" ->
            Op Arith "/" (/) 0xA3

        "lt" ->
            Op Compare "<" (\a b -> truth (a < b)) 0x63

        "le" ->
            Op Compare "<=" (\a b -> truth (a <= b)) 0x65

        "gt" ->
            Op Compare ">" (\a b -> truth (a > b)) 0x64

        "ge" ->
            Op Compare ">=" (\a b -> truth (a >= b)) 0x66

        "eq" ->
            Op Compare "==" (\a b -> truth (a == b)) 0x61

        "ne" ->
            Op Compare "!=" (\a b -> truth (a /= b)) 0x62

        "and" ->
            Op Logic "&&" (\a b -> truth (a /= 0 && b /= 0)) 0x71

        "or" ->
            Op Logic "||" (\a b -> truth (a /= 0 || b /= 0)) 0x72

        _ ->
            Op Arith name (\_ _ -> nan) 0x00


unary : String -> Op (Float -> Float)
unary name =
    case name of
        "neg" ->
            Op Arith "-" negate 0x9A

        "not" ->
            Op Logic "!" (\a -> truth (a == 0)) 0x45

        "sqrt" ->
            Op Function "sqrt" sqrt 0x9F

        "floor" ->
            Op Function "floor" (\a -> toFloat (floor a)) 0x9C

        "ceil" ->
            Op Function "ceil" (\a -> toFloat (ceiling a)) 0x9B

        _ ->
            Op Arith name (\_ -> nan) 0x00


truth : Bool -> Float
truth holds =
    if holds then
        1

    else
        0


nan : Float
nan =
    0 / 0

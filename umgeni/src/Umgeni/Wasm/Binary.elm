module Umgeni.Wasm.Binary exposing
    ( Code(..)
    , Export(..)
    , Function
    , Global
    , Local(..)
    , Module
    , Type(..)
    , block
    , br
    , brIf
    , bytes
    , call
    , drop
    , encode
    , end
    , f64
    , f64Add
    , f64ConvertI32U
    , f64Eq
    , f64Ne
    , forRange
    , get
    , globalGet
    , globalSet
    , i32
    , i32Add
    , i32DivU
    , i32Eqz
    , i32GeU
    , i32GtU
    , i32Mul
    , i32Sub
    , i32WrapI64
    , i64
    , i64And
    , i64Eqz
    , i64ExtendI32U
    , i64LtS
    , i64Or
    , i64ReinterpretF64
    , i64ShrU
    , i64Xor
    , ifElse
    , ifThen
    , ifValue
    , loadF64
    , loadI32
    , loadI64
    , loop
    , loopWhile
    , memoryCopy
    , memoryFill
    , memoryGrow
    , memorySize
    , select
    , set
    , shiftLeft
    , storeF64
    , storeI32
    , storeI64
    , tee
    , unreachable
    )

{-| A WebAssembly module, written out in the binary format with no
assembler between: the instructions this compiler uses, a function as its
instructions, and a module as its functions, globals and exports.

Code is kept as a tree of pieces and made one list of bytes at the end. A
local is written by name while a function is being put together, and given
its number when the function is written out: that way whoever writes an
expression need not know how many locals came before.

-}

import Bitwise
import Bytes exposing (Endianness(..))
import Bytes.Decode
import Bytes.Encode
import Dict exposing (Dict)
import Set exposing (Set)



-- A MODULE


{-| One memory, one imported function (`env.drain`, function 0), and the
module's own functions numbered from 1 in the order given.
-}
type alias Module =
    { functions : List Function
    , globals : List Global
    , pages : Int -- the memory to start with, in pages of 64 KiB
    , exports : List ( String, Export )
    }


type alias Function =
    { params : List Type
    , results : List Type
    , locals : List ( Local, Type ) -- the locals it declares: numbered first, in this order
    , code : List Code
    }


{-| A global is of a type and starts as a constant. All can be assigned.
-}
type alias Global =
    { type_ : Type
    , start : Code
    }


type Type
    = I32
    | I64
    | F64


type Export
    = Memory
    | FunctionNumber Int
    | GlobalNumber Int


{-| The module's bytes, section by section, each under the number the
binary format knows it by.
-}
encode : Module -> List Int
encode module_ =
    let
        signatures =
            distinct (drain :: List.map signature module_.functions)

        typeOf wanted =
            unsigned (Maybe.withDefault 0 (indexOf wanted signatures))
    in
    List.concat
        [ [ 0x00, 0x61, 0x73, 0x6D, 1, 0, 0, 0 ] -- "\0asm", version 1
        , section 1 (vector (List.map functionType signatures)) -- types
        , section 2 (vector [ string "env" ++ string "drain" ++ (0x00 :: typeOf drain) ]) -- imports
        , section 3 (vector (List.map (\function -> typeOf (signature function)) module_.functions)) -- functions, by type
        , section 5 (vector [ 0x00 :: unsigned module_.pages ]) -- memory
        , section 6 (vector (List.map global module_.globals)) -- globals
        , section 7 (vector (List.map export module_.exports)) -- exports
        , section 10 (vector (List.map body module_.functions)) -- code
        ]


{-| What a function takes and what it gives back. The module lists each
different signature once, and a function says which is its own.
-}
type alias Signature =
    { params : List Type
    , results : List Type
    }


signature : Function -> Signature
signature function =
    { params = function.params, results = function.results }


{-| The host's `drain` takes nothing and gives nothing back.
-}
drain : Signature
drain =
    { params = [], results = [] }


functionType : Signature -> List Int
functionType { params, results } =
    let
        types list =
            vector (List.map (\type_ -> [ typeByte type_ ]) list)
    in
    0x60 :: types params ++ types results


typeByte : Type -> Int
typeByte type_ =
    case type_ of
        I32 ->
            0x7F

        I64 ->
            0x7E

        F64 ->
            0x7C


{-| A global's type, the byte that says it can be assigned, and the code
that works out what it starts as.
-}
global : Global -> List Int
global { type_, start } =
    typeByte type_ :: 1 :: bytesOf Dict.empty start [ 0x0B ]


export : ( String, Export ) -> List Int
export ( name, what ) =
    string name
        ++ (case what of
                Memory ->
                    [ 0x02, 0 ]

                FunctionNumber index ->
                    0x00 :: unsigned index

                GlobalNumber index ->
                    0x03 :: unsigned index
           )


{-| A function's body: its locals' types, its code, and how long the two
are. The locals it declares come first; any other local the code names is
an f64, numbered as the code first uses it.
-}
body : Function -> List Int
body function =
    let
        declared =
            List.map (\( local, _ ) -> nameOf local) function.locals

        named =
            List.foldl firstUses { seen = Set.fromList declared, latestFirst = List.reverse declared } function.code

        names =
            List.reverse named.latestFirst

        numbers =
            Dict.fromList (List.indexedMap (\i name -> ( name, List.length function.params + i )) names)

        types =
            List.map (\( _, type_ ) -> typeByte type_) function.locals
                ++ List.repeat (List.length names - List.length declared) (typeByte F64)

        written =
            vector (List.map (\type_ -> [ 1, type_ ]) types) ++ List.foldr (bytesOf numbers) [ 0x0B ] function.code
    in
    unsigned (List.length written) ++ written


nameOf : Local -> String
nameOf local =
    case local of
        ByName name ->
            name

        Arg _ ->
            ""


{-| The locals a function's code has named: which they are, to tell one
that is new, and the order they were first used in, latest first.
-}
type alias Named =
    { seen : Set String
    , latestFirst : List String
    }


{-| The locals named so far, with any this code is first to use.
-}
firstUses : Code -> Named -> Named
firstUses code named =
    case code of
        Bytes _ ->
            named

        Get local ->
            use local named

        Set local ->
            use local named

        Tee local ->
            use local named

        Seq parts ->
            List.foldl firstUses named parts


use : Local -> Named -> Named
use local named =
    case local of
        ByName name ->
            if Set.member name named.seen then
                named

            else
                { seen = Set.insert name named.seen, latestFirst = name :: named.latestFirst }

        Arg _ ->
            named


{-| Code as bytes, in front of the bytes that follow it.
-}
bytesOf : Dict String Int -> Code -> List Int -> List Int
bytesOf numbers code rest =
    let
        numberOf local =
            case local of
                Arg index ->
                    index

                ByName name ->
                    Maybe.withDefault 0 (Dict.get name numbers)
    in
    case code of
        Bytes list ->
            list ++ rest

        Get local ->
            0x20 :: unsigned (numberOf local) ++ rest

        Set local ->
            0x21 :: unsigned (numberOf local) ++ rest

        Tee local ->
            0x22 :: unsigned (numberOf local) ++ rest

        Seq parts ->
            List.foldr (bytesOf numbers) rest parts



-- CODE


type Code
    = Bytes (List Int)
    | Get Local
    | Set Local
    | Tee Local
    | Seq (List Code)


{-| A parameter, by its position; or a local, by a name.
-}
type Local
    = Arg Int
    | ByName String


bytes : List Int -> Code
bytes =
    Bytes


get : Local -> Code
get =
    Get


set : Local -> Code
set =
    Set


tee : Local -> Code
tee =
    Tee


globalGet : Int -> Code
globalGet index =
    Bytes (0x23 :: unsigned index)


globalSet : Int -> Code
globalSet index =
    Bytes (0x24 :: unsigned index)


call : Int -> Code
call function =
    Bytes (0x10 :: unsigned function)



-- constants


i32 : Int -> Code
i32 value =
    Bytes (0x41 :: signed value)


{-| A 64-bit whole number, which may be as far from zero as -2^63.
-}
i64 : Int -> Code
i64 value =
    Bytes (0x42 :: signed value)


f64 : Float -> Code
f64 value =
    Bytes (0x44 :: float64 value)



-- memory: each reads or writes at the address on the stack plus an offset


loadI32 : Int -> Code
loadI32 =
    atOffset 0x28 2


storeI32 : Int -> Code
storeI32 =
    atOffset 0x36 2


loadI64 : Int -> Code
loadI64 =
    atOffset 0x29 3


storeI64 : Int -> Code
storeI64 =
    atOffset 0x37 3


loadF64 : Int -> Code
loadF64 =
    atOffset 0x2B 3


storeF64 : Int -> Code
storeF64 =
    atOffset 0x39 3


atOffset : Int -> Int -> Int -> Code
atOffset op alignment offset =
    Bytes (op :: alignment :: unsigned offset)


memorySize : Code
memorySize =
    Bytes [ 0x3F, 0x00 ]


memoryGrow : Code
memoryGrow =
    Bytes [ 0x40, 0x00 ]


{-| Takes where to, where from and how many bytes.
-}
memoryCopy : Code
memoryCopy =
    Bytes [ 0xFC, 0x0A, 0x00, 0x00 ]


{-| Takes where, the byte and how many.
-}
memoryFill : Code
memoryFill =
    Bytes [ 0xFC, 0x0B, 0x00 ]



-- control


{-| An `if` that leaves nothing on the stack.
-}
ifThen : List Code -> List Code -> Code
ifThen condition then_ =
    Seq [ Seq condition, Bytes [ 0x04, 0x40 ], Seq then_, end ]


ifElse : List Code -> List Code -> List Code -> Code
ifElse condition then_ else_ =
    Seq [ Seq condition, Bytes [ 0x04, 0x40 ], Seq then_, Bytes [ 0x05 ], Seq else_, end ]


{-| An `if` whose branches each leave a value of the type.
-}
ifValue : Type -> List Code -> List Code -> List Code -> Code
ifValue type_ condition then_ else_ =
    Seq [ Seq condition, Bytes [ 0x04, typeByte type_ ], Seq then_, Bytes [ 0x05 ], Seq else_, end ]


{-| A loop that stops when `done` holds, looked at before each turn.
-}
loopWhile : List Code -> List Code -> Code
loopWhile done turn =
    Seq [ block, loop, Seq done, brIf 1, Seq turn, br 0, end, end ]


{-| for (local = from; local < to; local += step) turn
-}
forRange : { local : Local, from : Code, to : Code, step : Code } -> List Code -> Code
forRange { local, from, to, step } turn =
    Seq [ from, set local, loopWhile [ get local, to, i32GeU ] (turn ++ [ get local, step, i32Add, set local ]) ]


block : Code
block =
    Bytes [ 0x02, 0x40 ]


loop : Code
loop =
    Bytes [ 0x03, 0x40 ]


end : Code
end =
    Bytes [ 0x0B ]


{-| Leave so many blocks (or, of a loop, go round it again).
-}
br : Int -> Code
br depth =
    Bytes (0x0C :: unsigned depth)


brIf : Int -> Code
brIf depth =
    Bytes (0x0D :: unsigned depth)


unreachable : Code
unreachable =
    Bytes [ 0x00 ]


drop : Code
drop =
    Bytes [ 0x1A ]


select : Code
select =
    Bytes [ 0x1B ]



-- arithmetic


i32Eqz : Code
i32Eqz =
    Bytes [ 0x45 ]


i32GtU : Code
i32GtU =
    Bytes [ 0x4B ]


i32GeU : Code
i32GeU =
    Bytes [ 0x4F ]


i32Add : Code
i32Add =
    Bytes [ 0x6A ]


i32Sub : Code
i32Sub =
    Bytes [ 0x6B ]


i32Mul : Code
i32Mul =
    Bytes [ 0x6C ]


i32DivU : Code
i32DivU =
    Bytes [ 0x6E ]


{-| What is on the stack, moved so many bits up: times two to that many.
-}
shiftLeft : Int -> Code
shiftLeft bits =
    Seq [ i32 bits, Bytes [ 0x74 ] ]


i64Eqz : Code
i64Eqz =
    Bytes [ 0x50 ]


i64LtS : Code
i64LtS =
    Bytes [ 0x53 ]


i64And : Code
i64And =
    Bytes [ 0x83 ]


i64Or : Code
i64Or =
    Bytes [ 0x84 ]


i64Xor : Code
i64Xor =
    Bytes [ 0x85 ]


i64ShrU : Code
i64ShrU =
    Bytes [ 0x88 ]


i32WrapI64 : Code
i32WrapI64 =
    Bytes [ 0xA7 ]


i64ExtendI32U : Code
i64ExtendI32U =
    Bytes [ 0xAD ]


f64Eq : Code
f64Eq =
    Bytes [ 0x61 ]


f64Ne : Code
f64Ne =
    Bytes [ 0x62 ]


f64Add : Code
f64Add =
    Bytes [ 0xA0 ]


f64ConvertI32U : Code
f64ConvertI32U =
    Bytes [ 0xB8 ]


i64ReinterpretF64 : Code
i64ReinterpretF64 =
    Bytes [ 0xBD ]



-- NUMBERS AND NAMES AS BYTES


{-| A whole number that is not negative, seven bits to a byte, the low
bits first; every byte but the last has its top bit set (LEB128).
-}
unsigned : Int -> List Int
unsigned value =
    let
        low =
            modBy 128 value

        rest =
            floor (toFloat (value - low) / 128)
    in
    if rest == 0 then
        [ low ]

    else
        (low + 128) :: unsigned rest


{-| A whole number of either sign, the same way: it ends when what is left
is all the sign. The arithmetic is done on Floats, which hold whole numbers
exactly well past 32 bits, and -2^63 too, being a power of two.
-}
signed : Int -> List Int
signed value =
    let
        low =
            modBy 128 value

        rest =
            floor (toFloat (value - low) / 128)
    in
    if (rest == 0 && low < 64) || (rest == -1 && low >= 64) then
        [ low ]

    else
        (low + 128) :: signed rest


{-| A Float's eight bytes, the low byte first.
-}
float64 : Float -> List Int
float64 value =
    let
        fourBytes word =
            [ Bitwise.and 0xFF word
            , Bitwise.and 0xFF (Bitwise.shiftRightZfBy 8 word)
            , Bitwise.and 0xFF (Bitwise.shiftRightZfBy 16 word)
            , Bitwise.and 0xFF (Bitwise.shiftRightZfBy 24 word)
            ]

        twoWords =
            Bytes.Decode.map2 (\low high -> fourBytes low ++ fourBytes high)
                (Bytes.Decode.unsignedInt32 LE)
                (Bytes.Decode.unsignedInt32 LE)
    in
    Bytes.Encode.encode (Bytes.Encode.float64 LE value)
        |> Bytes.Decode.decode twoWords
        |> Maybe.withDefault []


string : String -> List Int
string text =
    unsigned (String.length text) ++ List.map Char.toCode (String.toList text)


{-| How many things, then the things.
-}
vector : List (List Int) -> List Int
vector items =
    unsigned (List.length items) ++ List.concat items


section : Int -> List Int -> List Int
section id content =
    id :: unsigned (List.length content) ++ content


indexOf : a -> List a -> Maybe Int
indexOf item items =
    List.indexedMap Tuple.pair items
        |> List.filter (\( _, candidate ) -> candidate == item)
        |> List.head
        |> Maybe.map Tuple.first


{-| Each different item once, in the order first met.
-}
distinct : List a -> List a
distinct items =
    let
        unlessSeen item seen =
            if List.member item seen then
                seen

            else
                seen ++ [ item ]
    in
    List.foldl unlessSeen [] items

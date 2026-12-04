module Umgeni.Wasm exposing (Layout, Pipeline, compilePipeline, crosses, inWasm)

{-| WebAssembly: a whole fused pipeline as one module, so that a token
does not leave the module's memory until it is output.

    a kernel               a function of its token's numbers, each an f64
    `>>`                   a call of the next kernel's function with the numbers
    `>>` from the last     the numbers stored in the output buffer, which the
      kernel                 host empties (it is told when the buffer is full)
    `<<`                   the token put on the kernel's worklist, last in
                             first out; the kernel works until the list is empty.
                             A tail feed (Umgeni.Pass.Tail) is the loop going
                             round again
    SortBy, GroupBy,       the kernels before it leave their tokens in a
      Reverse, ReduceBy      buffer instead; at the end of the stream the buffer
                             is sorted, reversed or reduced where it lies
                             (Umgeni.Wasm.Sort, Reverse and Reduce) and read out
                             to the kernels after
    state, arguments       globals, each an f64

A module's memory, from the bottom: the pipeline's parameters; the output
buffer; a buffer the host can leave many tokens in at once; a worklist for
each kernel that needs one; and then the heap, where the buffers before
sorts and the like grow, and memory with them. An instance is used again
for the next run, so a run allocates nothing.

All the arithmetic is f64, as JavaScript's is, and each whole-stream stage
leaves the order the JavaScript runtime leaves. So a module's output is
bit for bit what the JavaScript back end's is, and that is the test of it.

Not here yet: DupCat, DupZip, and a kernel with a prologue. A pipeline
that uses one keeps its other runs of kernels in WebAssembly and that run
in JavaScript (`inWasm` says which; Umgeni.Js does the choosing).

-}

import Umgeni.Ir exposing (FusedStage, Run(..), Stage(..), Statement(..))
import Umgeni.Lists as Lists exposing (mapThrough)
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Wasm.Binary as Binary exposing (..)
import Umgeni.Wasm.Expression as Expression exposing (Slots)
import Umgeni.Wasm.Reduce as Reduce
import Umgeni.Wasm.Reverse as Reverse
import Umgeni.Wasm.Sort as Sort


{-| Where a module's output and input buffers sit in its memory, and how
wide their tokens are: what a host must know to drive it.
-}
type alias Layout =
    { outBase : Int
    , outWidth : Int
    , inBase : Int
    , inWidth : Int
    , inTokens : Int
    }


type alias Pipeline =
    { bytes : List Int
    , layout : Layout
    }


{-| What is compiled to WebAssembly: runs of kernels with no prologue,
whose tokens can be handed to a function, and the stages that work on a
whole stream in place.
-}
inWasm : Run -> Bool
inWasm run =
    case run of
        Kernels stages ->
            List.all (\stage -> List.isEmpty stage.kernel.prologue && crosses stage.kernel.inputWidth) stages

        Whole (DupCat _ _) ->
            False

        Whole (DupZip _ _) ->
            False

        Whole _ ->
            True


{-| Whether a token so wide can be handed to a kernel. It goes as the
parameters of the kernel's function, a number each, and an engine allows a
function 1,000 parameters. A library compiled as its derivative in many
directions has tokens wider than that.
-}
crosses : Int -> Bool
crosses tokenWidth =
    tokenWidth <= 1000


{-| The runs (each of them `inWasm`) as a module: its bytes, and where its
buffers are. A host drives the module by what it exports: `init()` before
a run; `push(a0, …)` for a token, or `pushAll(n)` for n tokens left in the
input buffer; `end()` at the end of the stream; `out`, the global that
says how far the output buffer is filled; and `memory`.
-}
compilePipeline : List Run -> Int -> Int -> Pipeline
compilePipeline runs inputWidth pipelineParams =
    let
        sections =
            partition runs inputWidth

        outWidth =
            Maybe.withDefault inputWidth (Maybe.map .outputWidth (List.head (List.reverse sections)))

        places =
            place sections { params = pipelineParams, inputWidth = inputWidth, outputWidth = outWidth }
    in
    { bytes =
        Binary.encode
            { functions = inOrder (functions places)
            , globals = inOrder (globals places)
            , pages = places.pages
            , exports =
                [ ( "memory", Memory )
                , ( "push", FunctionNumber places.push )
                , ( "pushAll", FunctionNumber places.pushAll )
                , ( "init", FunctionNumber places.init )
                , ( "end", FunctionNumber places.end )
                , ( "out", GlobalNumber places.outPointer )
                ]
            }
    , layout =
        { outBase = places.outBase
        , outWidth = outWidth
        , inBase = places.inBase
        , inWidth = inputWidth
        , inTokens = inTokens
        }
    }



-- SECTIONS: kernels, and what is done to their output before the next read it


{-| A run of kernels, and the whole-stream stages applied to what they
leave before the next section reads it (the last section has none). A
pipeline that starts or ends with such a stage has a section with no
kernels there.
-}
type alias Section =
    { stages : List FusedStage
    , inputWidth : Int
    , outputWidth : Int -- what the kernels leave: how wide the buffer's tokens are
    , barriers : List Stage
    }


partition : List Run -> Int -> List Section
partition runs inputWidth =
    let
        atEnd =
            List.foldl addRun { filling = noKernels inputWidth, filled = [], width = inputWidth } runs
    in
    if List.isEmpty atEnd.filling.barriers then
        List.reverse (atEnd.filling :: atEnd.filled)

    else
        List.reverse (noKernels atEnd.width :: atEnd.filling :: atEnd.filled)


{-| The sections as far as the runs have been read: the one being filled,
those before it (the latest first), and how wide the stream is by now.
-}
type alias Partition =
    { filling : Section
    , filled : List Section
    , width : Int
    }


noKernels : Int -> Section
noKernels width =
    { stages = [], inputWidth = width, outputWidth = width, barriers = [] }


{-| Kernels join the section being filled, unless it has barriers already:
then they start a new one, which reads what the barriers leave. A
whole-stream stage is one more barrier.
-}
addRun : Run -> Partition -> Partition
addRun run soFar =
    let
        filling =
            soFar.filling

        behind stage =
            { filling | barriers = filling.barriers ++ [ stage ] }
    in
    case run of
        Whole Identity ->
            soFar

        Kernels stages ->
            addKernels stages soFar

        Whole (ReduceBy reduced keys fields) ->
            { soFar | filling = behind (ReduceBy reduced keys fields), width = reduced }

        Whole stage ->
            { soFar | filling = behind stage }


addKernels : List FusedStage -> Partition -> Partition
addKernels stages soFar =
    let
        filling =
            soFar.filling

        after =
            List.head (List.reverse stages)
                |> Maybe.map (\last -> last.kernel.outputWidth)
                |> Maybe.withDefault soFar.width
    in
    if List.isEmpty filling.barriers then
        { soFar | filling = { filling | stages = filling.stages ++ stages, outputWidth = after }, width = after }

    else
        { filling = { stages = stages, inputWidth = soFar.width, outputWidth = after, barriers = [] }
        , filled = filling :: soFar.filled
        , width = after
        }



-- PLACES: where everything is, in the module and in its memory


{-| A module's functions and globals are known by number, and a function
may call one that is written after it. So, before any code, everything is
given its number and its place in memory. Function 0 is the host's
`drain`, which the module calls when the output buffer is full.
-}
type alias Places =
    { parts : List Part
    , inputWidth : Int
    , outputWidth : Int

    -- memory
    , outBase : Int
    , outLimit : Int
    , inBase : Int
    , heapStart : Int
    , pages : Int

    -- globals
    , outPointer : Int -- how far the output buffer is filled
    , heap : Int -- where the heap now ends
    , limit : Int -- where memory ends

    -- functions
    , ensure : Int -- ensure(bytes): there is so much room above the heap, memory grown if need be
    , sort : Int
    , reverse : Int
    , init : Int
    , end : Int
    , push : Int
    , pushAll : Int
    }


{-| A section's place: its kernels' slots; its entry, which takes a token
in; its emit, which its last kernel calls; and, unless it is the last
section, the buffer its output goes to.
-}
type alias Part =
    { inputWidth : Int
    , outputWidth : Int
    , slots : List Slot
    , entry : Int
    , emit : Int
    , out : Maybe Buffer
    }


{-| A kernel's place: its worklist's stretch of memory; the globals that
hold where the worklist is filled to, its arguments and its state; its
function for a token and its function for the end of the stream; and the
function its `>>` calls.
-}
type alias Slot =
    { stage : FusedStage
    , looping : Looping
    , stackBase : Int
    , stackEnd : Int
    , stackPointer : Int
    , args : Int -- the first of its arguments' globals
    , state : Int -- the first of its state's globals
    , body : Int
    , flush : Int
    , next : Int
    }


{-| A buffer on the heap: the globals that hold where it starts and where
it is filled to, and what is done to it at the end of the stream.
-}
type alias Buffer =
    { base : Int
    , top : Int
    , barriers : List Barrier
    }


type Barrier
    = SortedBy (List Int) -- the keys' fields, the first the major one
    | Backwards
    | Reduced Int Reduce.Reduction -- by the function of this number


{-| The next function's number, the next global's, and the first byte of
memory not yet given to anything.
-}
type alias Free =
    { function : Int
    , global : Int
    , memory : Int
    }


page : Int
page =
    65536


{-| How many tokens the output buffer holds, and the host's input buffer.
-}
outTokens : Int
outTokens =
    256


inTokens : Int
inTokens =
    256


{-| A worklist is 32 KiB, or room for 64 tokens if they are wide: a
library compiled as its derivative has tokens many times as wide, and ten
of them is not a worklist.
-}
stackBytes : Int -> Int
stackBytes tokenWidth =
    max (2 ^ 15) (64 * 8 * tokenWidth)


place : List Section -> { params : Int, inputWidth : Int, outputWidth : Int } -> Places
place sections { params, inputWidth, outputWidth } =
    let
        outBase =
            8 * params

        outLimit =
            outBase + 8 * outputWidth * outTokens

        inBase =
            outLimit

        -- global 0 is the output pointer and function 1 is ensure
        ( parts, free ) =
            mapThrough placePart
                (Lists.mapWithPosition (\position section -> { isLast = position.isLast, section = section }) sections)
                { function = 2, global = 1, memory = inBase + 8 * inputWidth * inTokens }
    in
    { parts = parts
    , inputWidth = inputWidth
    , outputWidth = outputWidth
    , outBase = outBase
    , outLimit = outLimit
    , inBase = inBase
    , heapStart = free.memory
    , pages = ceiling (toFloat (free.memory + page) / toFloat page)
    , outPointer = 0
    , heap = free.global
    , limit = free.global + 1
    , ensure = 1
    , sort = free.function
    , reverse = free.function + 1
    , init = free.function + 2
    , end = free.function + 3
    , push = free.function + 4
    , pushAll = free.function + 5
    }


placePart : { isLast : Bool, section : Section } -> Free -> ( Part, Free )
placePart { isLast, section } free =
    let
        emit =
            free.function

        entry =
            free.function + 1

        ( slots, afterSlots ) =
            mapThrough placeSlot section.stages { free | function = free.function + 2 }

        ( out, afterBuffer ) =
            if isLast then
                ( Nothing, afterSlots )

            else
                Tuple.mapFirst Just (placeBuffer section.barriers afterSlots)
    in
    ( { inputWidth = section.inputWidth
      , outputWidth = section.outputWidth
      , slots = chain emit slots
      , entry = entry
      , emit = emit
      , out = out
      }
    , afterBuffer
    )


{-| A buffer's two globals, and a function for each ReduceBy done to it.
-}
placeBuffer : List Stage -> Free -> ( Buffer, Free )
placeBuffer barriers free =
    let
        ( placed, afterBarriers ) =
            mapThrough placeBarrier barriers { free | global = free.global + 2 }
    in
    ( { base = free.global, top = free.global + 1, barriers = List.concat placed }
    , afterBarriers
    )


placeSlot : FusedStage -> Free -> ( Slot, Free )
placeSlot stage free =
    let
        looping =
            Tail.looping stage.kernel.body

        stack =
            if looping == Worklist then
                stackBytes stage.kernel.inputWidth

            else
                0

        argCount =
            List.length (List.concat stage.args)

        stateCount =
            List.length stage.kernel.stateInit
    in
    ( { stage = stage
      , looping = looping
      , stackBase = free.memory
      , stackEnd = free.memory + stack
      , stackPointer = free.global
      , args = free.global + 1
      , state = free.global + 1 + argCount
      , body = free.function
      , flush = free.function + 1
      , next = 0
      }
    , { function = free.function + 2
      , global = free.global + 1 + argCount + stateCount
      , memory = free.memory + stack
      }
    )


{-| Each kernel's `>>` calls the kernel after it; the last calls the
section's emit.
-}
chain : Int -> List Slot -> List Slot
chain emit slots =
    List.map2 (\slot next -> { slot | next = next }) slots (List.drop 1 (List.map .body slots) ++ [ emit ])


{-| A ReduceBy has a function of its own, since its operators are its own;
a sort or a reversal calls the one function there is for it.
-}
placeBarrier : Stage -> Free -> ( List Barrier, Free )
placeBarrier stage free =
    case stage of
        SortBy keys ->
            ( [ SortedBy keys ], free )

        GroupBy keys _ ->
            -- key order is all GroupBy promises, and a sort gives it
            ( [ SortedBy keys ], free )

        Reverse ->
            ( [ Backwards ], free )

        ReduceBy width keys fields ->
            ( [ Reduced free.function { width = width, keys = keys, fields = fields } ]
            , { free | function = free.function + 1 }
            )

        _ ->
            ( [], free )



-- GLOBALS


globals : Places -> List (Numbered Global)
globals places =
    List.concat
        [ [ address places.outPointer places.outBase ]
        , List.concatMap partGlobals places.parts
        , [ address places.heap places.heapStart
          , address places.limit (places.pages * page)
          ]
        ]


partGlobals : Part -> List (Numbered Global)
partGlobals part =
    List.concatMap slotGlobals part.slots
        ++ (case part.out of
                Just buffer ->
                    [ address buffer.base 0, address buffer.top 0 ]

                Nothing ->
                    []
           )


slotGlobals : Slot -> List (Numbered Global)
slotGlobals slot =
    address slot.stackPointer slot.stackBase
        :: numbers slot.args (List.length (List.concat slot.stage.args))
        ++ numbers slot.state (List.length slot.stage.kernel.stateInit)


{-| A global that holds an address, and the address it starts as.
-}
address : Int -> Int -> Numbered Global
address number start =
    { number = number, item = { type_ = I32, start = i32 start } }


{-| So many globals from this number on, each an f64 that starts as 0.
-}
numbers : Int -> Int -> List (Numbered Global)
numbers first count =
    List.map (\i -> { number = first + i, item = { type_ = F64, start = f64 0 } }) (List.range 0 (count - 1))



-- FUNCTIONS


functions : Places -> List (Numbered Function)
functions places =
    List.concat
        [ [ Numbered places.ensure (ensure places) ]
        , List.concatMap (partFunctions places) places.parts
        , [ Numbered places.sort (Sort.sort { heap = places.heap, ensure = places.ensure })
          , Numbered places.reverse Reverse.reverse
          , Numbered places.init (init places)
          , Numbered places.end (endOfStream places)
          , Numbered places.push (push places)
          , Numbered places.pushAll (pushAll places)
          ]
        ]


partFunctions : Places -> Part -> List (Numbered Function)
partFunctions places part =
    List.concat
        [ [ Numbered part.emit (partEmit places part)
          , Numbered part.entry (partEntry part)
          ]
        , List.concatMap slotFunctions part.slots
        , case part.out of
            Just buffer ->
                List.filterMap (reduction buffer) buffer.barriers

            Nothing ->
                []
        ]


slotFunctions : Slot -> List (Numbered Function)
slotFunctions slot =
    [ Numbered slot.body (kernelBody slot)
    , Numbered slot.flush (kernelFlush slot)
    ]


{-| The function that reduces a buffer, if that is what is done to it.
-}
reduction : Buffer -> Barrier -> Maybe (Numbered Function)
reduction buffer barrier =
    case barrier of
        Reduced function how ->
            Just (Numbered function (Reduce.reduce how { base = buffer.base, top = buffer.top }))

        _ ->
            Nothing


{-| ensure(bytes): the heap has so many bytes free above it, memory grown
by whole pages if it has not.
-}
ensure : Places -> Function
ensure places =
    let
        need =
            ByName "need"

        pagesShort =
            [ get need, globalGet places.limit, i32Sub, i32 (page - 1), i32Add, i32 page, i32DivU ]
    in
    { params = [ I32 ]
    , results = []
    , locals = [ ( need, I32 ) ]
    , code =
        [ Seq [ globalGet places.heap, get (Arg 0), i32Add, set need ]
        , ifThen [ get need, globalGet places.limit, i32GtU ]
            [ Seq [ Seq pagesShort, memoryGrow, drop ]
            , Seq [ memorySize, i32 page, i32Mul, globalSet places.limit ]
            ]
        ]
    }


{-| What a section's last kernel calls with a token. Before a whole-stream
stage, the token goes on the end of the section's buffer, which is the top
of the heap. From the last section it goes in the output buffer, and when
that is full the host is called to empty it.
-}
partEmit : Places -> Part -> Function
partEmit places part =
    let
        width =
            part.outputWidth
    in
    { params = List.repeat width F64
    , results = []
    , locals = []
    , code =
        case part.out of
            Just buffer ->
                [ Seq [ i32 (8 * width), call places.ensure ]
                , append buffer.top (arguments width)
                , Seq [ globalGet buffer.top, globalSet places.heap ]
                ]

            Nothing ->
                [ append places.outPointer (arguments width)
                , ifThen [ globalGet places.outPointer, i32 places.outLimit, i32GeU ] [ call drain ]
                ]
    }


drain : Int
drain =
    0


{-| What takes a token into a section: its first kernel, or its emit if it
has no kernels.
-}
partEntry : Part -> Function
partEntry part =
    let
        first =
            Maybe.withDefault part.emit (Maybe.map .body (List.head part.slots))
    in
    { params = List.repeat part.inputWidth F64
    , results = []
    , locals = []
    , code = arguments part.inputWidth ++ [ call first ]
    }


{-| init(): the heap and the output buffer empty again, and each kernel as
it starts.
-}
init : Places -> Function
init places =
    { params = []
    , results = []
    , locals = []
    , code =
        [ Seq [ i32 places.outBase, globalSet places.outPointer ]
        , Seq [ i32 places.heapStart, globalSet places.heap ]
        , Seq [ memorySize, i32 page, i32Mul, globalSet places.limit ]
        , Seq (List.filterMap (\part -> Maybe.map (open places) part.out) (List.take 1 places.parts))
        , Seq (List.map kernelStart (List.concatMap .slots places.parts))
        ]
    }


{-| A kernel as it starts: its worklist empty; its arguments worked out
from the pipeline's parameters, which the host has left at the bottom of
memory; and its state, which may read its arguments.
-}
kernelStart : Slot -> Code
kernelStart slot =
    let
        nowhere =
            Expression.nowhere

        fromMemory =
            { nowhere | param = \i -> Seq [ i32 0, loadF64 (8 * i) ] }

        own =
            { nowhere | param = \i -> globalGet (slot.args + i), state = \i -> globalGet (slot.state + i) }

        argument i given =
            Seq [ Expression.number fromMemory given, globalSet (slot.args + i) ]

        state i initial =
            Seq [ Expression.number own initial, globalSet (slot.state + i) ]
    in
    Seq
        [ Seq [ i32 slot.stackBase, globalSet slot.stackPointer ]
        , Seq (List.indexedMap argument (List.concat slot.stage.args))
        , Seq (List.indexedMap state slot.stage.kernel.stateInit)
        ]


{-| A buffer opens at the top of the heap: empty, and above everything
there so far.
-}
open : Places -> Buffer -> Code
open places buffer =
    Seq [ globalGet places.heap, globalSet buffer.base, globalGet places.heap, globalSet buffer.top ]


{-| end(): each section finished in turn. Its kernels flush; then what is
in its buffer is sorted, reversed or reduced, and read out token by token
to the next section. It gives back how far the output buffer is filled, so
that the host need not ask.
-}
endOfStream : Places -> Function
endOfStream places =
    { params = []
    , results = [ I32 ]
    , locals = [ ( cursor, I32 ) ]
    , code = List.map2 (finish places) places.parts (tails places.parts) ++ [ globalGet places.outPointer ]
    }


{-| The local that goes along a buffer, token by token.
-}
cursor : Local
cursor =
    ByName "cursor"


{-| A section finished, with the sections that follow it to hand on to.
-}
finish : Places -> Part -> List Part -> Code
finish places part following =
    let
        flushed =
            List.map (\slot -> call slot.flush) part.slots
    in
    case ( part.out, following ) of
        ( Just buffer, next :: _ ) ->
            Seq (flushed ++ handOn places part.outputWidth buffer next)

        _ ->
            Seq flushed


{-| What is in a section's buffer, its tokens `width` numbers each, sorted,
reversed or reduced and then read out to the next section. The next
section's buffer starts at the top of the heap, above this one.
-}
handOn : Places -> Int -> Buffer -> Part -> List Code
handOn places width buffer next =
    List.map (barrierCode places width buffer) buffer.barriers
        ++ [ Seq (List.filterMap (Maybe.map (open places)) [ next.out ])
           , stream
                { from = globalGet buffer.base
                , to = globalGet buffer.top
                , stride = 8 * width
                , width = next.inputWidth
                , into = next.entry
                }
           ]


barrierCode : Places -> Int -> Buffer -> Barrier -> Code
barrierCode places width buffer how =
    let
        wholeBuffer =
            [ globalGet buffer.base, globalGet buffer.top, i32 (8 * width) ]
    in
    case how of
        SortedBy keys ->
            -- a sort by each key, the least first: each keeps the order the one before left
            Seq (List.map (\key -> Seq (wholeBuffer ++ [ i32 (8 * key), call places.sort ])) (List.reverse keys))

        Backwards ->
            Seq (wholeBuffer ++ [ call places.reverse ])

        Reduced function _ ->
            call function


{-| push(a0, …): a token into the first section.
-}
push : Places -> Function
push places =
    { params = List.repeat places.inputWidth F64
    , results = [ I32 ]
    , locals = []
    , code = arguments places.inputWidth ++ [ call (firstEntry places), globalGet places.outPointer ]
    }


{-| pushAll(n): the n tokens the host left in the input buffer, into the
first section.
-}
pushAll : Places -> Function
pushAll places =
    let
        last =
            ByName "end"

        tokenBytes =
            8 * places.inputWidth
    in
    { params = [ I32 ]
    , results = [ I32 ]
    , locals = [ ( last, I32 ), ( cursor, I32 ) ]
    , code =
        [ Seq [ get (Arg 0), i32 tokenBytes, i32Mul, i32 places.inBase, i32Add, set last ]
        , stream
            { from = i32 places.inBase
            , to = get last
            , stride = tokenBytes
            , width = places.inputWidth
            , into = firstEntry places
            }
        , globalGet places.outPointer
        ]
    }


firstEntry : Places -> Int
firstEntry places =
    Maybe.withDefault 0 (Maybe.map .entry (List.head places.parts))


{-| The tokens from one address to another, `stride` bytes apart: the first
`width` numbers of each handed to the function `into`.
-}
stream : { from : Code, to : Code, stride : Int, width : Int, into : Int } -> Code
stream { from, to, stride, width, into } =
    forRange { local = cursor, from = from, to = to, step = i32 stride }
        (List.map (\i -> Seq [ get cursor, loadF64 (8 * i) ]) (List.range 0 (width - 1)) ++ [ call into ])


{-| A token's numbers stored at the address a global holds, and the global
moved past them: a token put on a worklist, or on the end of a buffer.
-}
append : Int -> List Code -> Code
append pointer values =
    Seq
        (List.indexedMap (\i value -> Seq [ globalGet pointer, value, storeF64 (8 * i) ]) values
            ++ [ globalGet pointer, i32 (8 * List.length values), i32Add, globalSet pointer ]
        )


{-| A function's first so many parameters, each read.
-}
arguments : Int -> List Code
arguments count =
    List.map (\i -> get (Arg i)) (List.range 0 (count - 1))



-- A KERNEL


{-| A kernel's function for a token: its body, as it loops
(Umgeni.Pass.Tail says what the ways are).
-}
kernelBody : Slot -> Function
kernelBody slot =
    { params = List.repeat slot.stage.kernel.inputWidth F64
    , results = []
    , locals = []
    , code =
        case slot.looping of
            Straight ->
                body slot

            Loop ->
                roundOneToken slot

            Worklist ->
                untilListIsEmpty slot
    }


{-| The body's statements. Straight through, the token is read from the
function's parameters. A kernel that feeds itself reads it from locals
instead, since a tail feed writes the next token over them.
-}
body : Slot -> List Code
body slot =
    let
        input i =
            if slot.looping == Straight then
                get (Arg i)

            else
                get (token i)
    in
    statements { slot = slot, reads = reading slot input, ifsAround = 0, path = "" } slot.stage.kernel.body


token : Int -> Local
token i =
    ByName ("token " ++ String.fromInt i)


{-| A kernel whose feeds are all tail feeds loops over its one token with
no list: the token into the locals, and the body, which a tail feed sends
round again.
-}
roundOneToken : Slot -> List Code
roundOneToken slot =
    List.concat
        [ List.indexedMap (\i argument -> Seq [ argument, set (token i) ]) (arguments slot.stage.kernel.inputWidth)
        , [ block, loop ]
        , body slot
        , [ br 1, Binary.end, Binary.end ]
        ]


{-| With a worklist, the token is put on the list and taken off again;
then the body runs, and at the bottom the next token is taken off, until
the list is empty. That goes depth first, as the JavaScript does.
-}
untilListIsEmpty : Slot -> List Code
untilListIsEmpty slot =
    let
        width =
            slot.stage.kernel.inputWidth

        fromList i =
            Seq [ globalGet slot.stackPointer, loadF64 (8 * i), set (token i) ]

        takeOff =
            Seq
                (Seq [ globalGet slot.stackPointer, i32 (8 * width), i32Sub, globalSet slot.stackPointer ]
                    :: List.map fromList (List.range 0 (width - 1))
                )
    in
    List.concat
        [ [ append slot.stackPointer (arguments width)
          , takeOff
          , block
          , loop
          ]
        , body slot
        , [ Seq [ globalGet slot.stackPointer, i32 slot.stackBase, i32GtU, i32Eqz, brIf 1 ]
          , takeOff
          , br 0
          , Binary.end
          , Binary.end
          ]
        ]


{-| A kernel's function for the end of the stream. There is no token then.
-}
kernelFlush : Slot -> Function
kernelFlush slot =
    { params = []
    , results = []
    , locals = []
    , code =
        statements
            { slot = slot, reads = reading slot (\_ -> unreachable), ifsAround = 0, path = "" }
            slot.stage.kernel.flush
    }


{-| How an expression reads a kernel's slots: its arguments and its state
are globals, a Nile local is a local of the function, by its name, and the
token is read as said.
-}
reading : Slot -> (Int -> Code) -> Slots
reading slot input =
    { param = \i -> globalGet (slot.args + i)
    , state = \i -> globalGet (slot.state + i)
    , input = input
    , local = \name -> ByName ("nile " ++ name)
    }


{-| What is around a statement in a kernel's function.
-}
type alias Surroundings =
    { slot : Slot -- the kernel's place
    , reads : Slots -- how an expression there reads the kernel's slots: in a flush there is no token to read
    , ifsAround : Int -- how far a tail feed must jump to reach the loop round the body
    , path : String -- which statement of the body this is, so that each tail feed has locals no other has
    }


statements : Surroundings -> List Statement -> List Code
statements surroundings =
    List.indexedMap (\i -> statement { surroundings | path = surroundings.path ++ "." ++ String.fromInt i })


statement : Surroundings -> Statement -> Code
statement surroundings aStatement =
    let
        slot =
            surroundings.slot

        number =
            Expression.number surroundings.reads
    in
    case aStatement of
        Let name value ->
            Seq [ number value, set (surroundings.reads.local name) ]

        Assign name value ->
            Seq [ number value, set (surroundings.reads.local name) ]

        SetState index value ->
            Seq [ number value, globalSet (slot.state + index) ]

        Emit values ->
            Seq (List.map number values ++ [ call slot.next ])

        Feed values ->
            feed slot (List.map number values)

        TailFeed values ->
            tailFeed surroundings (List.map number values)

        If condition then_ else_ ->
            branches surroundings (Expression.truth surroundings.reads condition) then_ else_

        Forward _ ->
            -- a mid-stream ⇒ is compiled away before a kernel is done
            Seq []


{-| `<<`: the token onto the kernel's worklist. A list with no room for it
stops the module, before anything is written past the list's end.
-}
feed : Slot -> List Code -> Code
feed slot values =
    let
        lastRoom =
            slot.stackEnd - 8 * List.length values
    in
    Seq
        [ ifThen [ globalGet slot.stackPointer, i32 lastRoom, i32GtU ] [ unreachable ]
        , append slot.stackPointer values
        ]


{-| A tail feed. The new token is worked out whole, since its numbers read
the old one's; then it is put in the old one's locals, and the body goes
round again. A tail feed is only ever in a body that loops (Pass.Tail marks
none anywhere else), so the token is always in locals here.
-}
tailFeed : Surroundings -> List Code -> Code
tailFeed surroundings values =
    let
        waiting i =
            ByName ("next" ++ surroundings.path ++ " " ++ String.fromInt i)
    in
    Seq
        [ Seq (List.indexedMap (\i value -> Seq [ value, set (waiting i) ]) values)
        , Seq (List.indexedMap (\i _ -> Seq [ get (waiting i), set (token i) ]) values)
        , br surroundings.ifsAround
        ]


{-| An `if`. Its branches are one block further from the loop round the
body.
-}
branches : Surroundings -> Code -> List Statement -> List Statement -> Code
branches surroundings holds then_ else_ =
    let
        inside branch =
            statements { surroundings | ifsAround = surroundings.ifsAround + 1, path = surroundings.path ++ branch }
    in
    if List.isEmpty else_ then
        ifThen [ holds ] (inside "t" then_)

    else
        ifElse [ holds ] (inside "t" then_) (inside "e" else_)



-- HELPERS


{-| A function or a global of the module, with the number it is known by.
-}
type alias Numbered a =
    { number : Int
    , item : a
    }


{-| Things by number, in the order of their numbers.
-}
inOrder : List (Numbered a) -> List a
inOrder items =
    List.map .item (List.sortBy .number items)


{-| For each item of a list, the items after it.
-}
tails : List a -> List (List a)
tails items =
    case items of
        [] ->
            []

        _ :: rest ->
            rest :: tails rest

module Umgeni.Wasm exposing (Layout, Pipeline, compilePipeline, inWasm)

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
                             (Umgeni.Wasm.InPlace) and read out to the kernels after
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

import Umgeni.Ir exposing (FusedStage, Run(..), Stage(..), Stmt(..))
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Wasm.Binary as Binary exposing (..)
import Umgeni.Wasm.Expression as Expression exposing (Slots)
import Umgeni.Wasm.InPlace as InPlace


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


{-| What is compiled to WebAssembly: runs of kernels with no prologue, and
the stages that work on a whole stream in place.
-}
inWasm : Run -> Bool
inWasm run =
    case run of
        Kernels stages ->
            List.all (\st -> List.isEmpty st.kernel.prologue) stages

        Whole (DupCat _ _) ->
            False

        Whole (DupZip _ _) ->
            False

        Whole _ ->
            True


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

        m =
            place sections { params = pipelineParams, inputWidth = inputWidth, outputWidth = outWidth }
    in
    { bytes =
        Binary.encode
            { functions = inOrder (functions m)
            , globals = inOrder (globals m)
            , pages = m.pages
            , exports =
                [ ( "memory", Memory )
                , ( "push", FunctionNumber m.push )
                , ( "pushAll", FunctionNumber m.pushAll )
                , ( "init", FunctionNumber m.init )
                , ( "end", FunctionNumber m.end )
                , ( "out", GlobalNumber m.outPointer )
                ]
            }
    , layout = { outBase = m.outBase, outWidth = outWidth, inBase = m.inBase, inWidth = inputWidth, inTokens = inTokens }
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
        empty width =
            { stages = [], inputWidth = width, outputWidth = width, barriers = [] }

        -- the sections so far, the one being filled first; and how wide the stream is by now
        add run ( current, before, width ) =
            case run of
                Whole Identity ->
                    ( current, before, width )

                Kernels stages ->
                    let
                        after =
                            Maybe.withDefault width (Maybe.map (\st -> st.kernel.outputWidth) (List.head (List.reverse stages)))
                    in
                    if List.isEmpty current.barriers then
                        ( { current | stages = current.stages ++ stages, outputWidth = after }, before, after )

                    else
                        -- a new section reads what the barriers leave
                        ( { stages = stages, inputWidth = width, outputWidth = after, barriers = [] }, current :: before, after )

                Whole stage ->
                    ( { current | barriers = current.barriers ++ [ stage ] }
                    , before
                    , case stage of
                        ReduceBy reduced _ _ ->
                            reduced

                        _ ->
                            width
                    )

        ( last, earlier, widthAtEnd ) =
            List.foldl add ( empty inputWidth, [], inputWidth ) runs
    in
    if List.isEmpty last.barriers then
        List.reverse (last :: earlier)

    else
        List.reverse (empty widthAtEnd :: last :: earlier)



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
    , shape : Looping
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
    | Reduced Int InPlace.Reduction -- by the function of this number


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

        lastSection =
            List.length sections - 1

        -- global 0 is the output pointer and function 1 is ensure
        ( parts, free ) =
            mapThrough placePart
                (List.indexedMap (\p section -> ( p == lastSection, section )) sections)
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


placePart : ( Bool, Section ) -> Free -> ( Part, Free )
placePart ( isLast, section ) free =
    let
        ( emit, entry ) =
            ( free.function, free.function + 1 )

        ( slots, afterSlots ) =
            mapThrough placeSlot section.stages { free | function = free.function + 2 }

        ( out, afterBuffer ) =
            if isLast then
                ( Nothing, afterSlots )

            else
                let
                    ( barriers, afterBarriers ) =
                        mapThrough placeBarrier section.barriers { afterSlots | global = afterSlots.global + 2 }
                in
                ( Just { base = afterSlots.global, top = afterSlots.global + 1, barriers = List.concat barriers }, afterBarriers )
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


placeSlot : FusedStage -> Free -> ( Slot, Free )
placeSlot stage free =
    let
        shape =
            Tail.looping stage.kernel.body

        stack =
            if shape == Worklist then
                stackBytes stage.kernel.inputWidth

            else
                0

        argCount =
            List.length (List.concat stage.args)

        stateCount =
            List.length stage.kernel.stateInit
    in
    ( { stage = stage
      , shape = shape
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
            ( [ Reduced free.function { width = width, keys = keys, fields = fields } ], { free | function = free.function + 1 } )

        _ ->
            ( [], free )



-- GLOBALS


globals : Places -> List ( Int, ( Type, Code ) )
globals m =
    let
        ofSlot slot =
            ( slot.stackPointer, ( I32, i32 slot.stackBase ) )
                :: numbered slot.args (List.length (List.concat slot.stage.args))
                ++ numbered slot.state (List.length slot.stage.kernel.stateInit)

        -- so many f64s from this number on, each 0 to start with
        numbered first count =
            List.map (\i -> ( first + i, ( F64, f64 0 ) )) (List.range 0 (count - 1))

        ofPart part =
            List.concatMap ofSlot part.slots
                ++ (case part.out of
                        Just buffer ->
                            [ ( buffer.base, ( I32, i32 0 ) ), ( buffer.top, ( I32, i32 0 ) ) ]

                        Nothing ->
                            []
                   )
    in
    List.concat
        [ [ ( m.outPointer, ( I32, i32 m.outBase ) ) ]
        , List.concatMap ofPart m.parts
        , [ ( m.heap, ( I32, i32 m.heapStart ) )
          , ( m.limit, ( I32, i32 (m.pages * page) ) )
          ]
        ]



-- FUNCTIONS


functions : Places -> List ( Int, Function )
functions m =
    let
        ofSlot slot =
            [ ( slot.body, kernelBody slot )
            , ( slot.flush, kernelFlush slot )
            ]

        ofBarrier buffer barrier =
            case barrier of
                Reduced function reduction ->
                    [ ( function, InPlace.reduce reduction { base = buffer.base, top = buffer.top } ) ]

                _ ->
                    []

        ofPart part =
            List.concat
                [ [ ( part.emit, partEmit m part )
                  , ( part.entry, partEntry part )
                  ]
                , List.concatMap ofSlot part.slots
                , case part.out of
                    Just buffer ->
                        List.concatMap (ofBarrier buffer) buffer.barriers

                    Nothing ->
                        []
                ]
    in
    List.concat
        [ [ ( m.ensure, ensure m ) ]
        , List.concatMap ofPart m.parts
        , [ ( m.sort, InPlace.sort { heap = m.heap, ensure = m.ensure } )
          , ( m.reverse, InPlace.reverse )
          , ( m.init, init m )
          , ( m.end, endOfStream m )
          , ( m.push, push m )
          , ( m.pushAll, pushAll m )
          ]
        ]


{-| ensure(bytes): the heap has so many bytes free above it, memory grown
by whole pages if it has not.
-}
ensure : Places -> Function
ensure m =
    let
        need =
            ByName "need"
    in
    { params = [ I32 ]
    , results = []
    , locals = [ ( need, I32 ) ]
    , code =
        [ Seq [ globalGet m.heap, get (Arg 0), i32Add, set need ]
        , ifThen [ get need, globalGet m.limit, i32GtU ]
            [ Seq [ get need, globalGet m.limit, i32Sub, i32 (page - 1), i32Add, i32 page, i32DivU, memoryGrow, drop ]
            , Seq [ memorySize, i32 page, i32Mul, globalSet m.limit ]
            ]
        ]
    }


{-| What a section's last kernel calls with a token. Before a whole-stream
stage, the token goes on the end of the section's buffer, which is the top
of the heap. From the last section it goes in the output buffer, and when
that is full the host is called to empty it.
-}
partEmit : Places -> Part -> Function
partEmit m part =
    let
        w =
            part.outputWidth
    in
    { params = List.repeat w F64
    , results = []
    , locals = []
    , code =
        case part.out of
            Just buffer ->
                [ Seq [ i32 (8 * w), call m.ensure ]
                , append buffer.top (arguments w)
                , Seq [ globalGet buffer.top, globalSet m.heap ]
                ]

            Nothing ->
                [ append m.outPointer (arguments w)
                , ifThen [ globalGet m.outPointer, i32 m.outLimit, i32GeU ] [ call drain ]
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
    { params = List.repeat part.inputWidth F64
    , results = []
    , locals = []
    , code = arguments part.inputWidth ++ [ call (Maybe.withDefault part.emit (Maybe.map .body (List.head part.slots))) ]
    }


{-| init(): the heap, the output buffer and the worklists empty again; each
kernel's arguments worked out from the pipeline's parameters, which the
host has left at the bottom of memory; and each kernel's state as it
starts.
-}
init : Places -> Function
init m =
    let
        nowhere =
            Expression.nowhere

        fromMemory =
            { nowhere | param = \i -> Seq [ i32 0, loadF64 (8 * i) ] }

        ofSlot slot =
            let
                own =
                    { nowhere | param = \i -> globalGet (slot.args + i), state = \i -> globalGet (slot.state + i) }
            in
            Seq
                [ Seq [ i32 slot.stackBase, globalSet slot.stackPointer ]
                , Seq (List.indexedMap (\i arg -> Seq [ Expression.number fromMemory arg, globalSet (slot.args + i) ]) (List.concat slot.stage.args))
                , Seq (List.indexedMap (\i e -> Seq [ Expression.number own e, globalSet (slot.state + i) ]) slot.stage.kernel.stateInit)
                ]
    in
    { params = []
    , results = []
    , locals = []
    , code =
        [ Seq [ i32 m.outBase, globalSet m.outPointer, i32 m.heapStart, globalSet m.heap, memorySize, i32 page, i32Mul, globalSet m.limit ]
        , Seq (List.filterMap (\part -> Maybe.map (open m) part.out) (List.take 1 m.parts))
        , Seq (List.map ofSlot (List.concatMap .slots m.parts))
        ]
    }


{-| A buffer opens at the top of the heap: empty, and above everything
there so far.
-}
open : Places -> Buffer -> Code
open m buffer =
    Seq [ globalGet m.heap, globalSet buffer.base, globalGet m.heap, globalSet buffer.top ]


{-| end(): each section finished in turn. Its kernels flush; then what is
in its buffer is sorted, reversed or reduced, and read out token by token
to the next section. It gives back how far the output buffer is filled, so
that the host need not ask.
-}
endOfStream : Places -> Function
endOfStream m =
    let
        cur =
            ByName "cur"

        finish part following =
            Seq
                (List.map (\slot -> call slot.flush) part.slots
                    ++ (case ( part.out, following ) of
                            ( Just buffer, next :: _ ) ->
                                let
                                    wb =
                                        8 * part.outputWidth
                                in
                                List.map (barrier buffer wb) buffer.barriers
                                    ++ [ -- the next section's buffer starts at the top of the heap, above this one
                                         Seq (List.filterMap (Maybe.map (open m)) [ next.out ])
                                       , stream cur (globalGet buffer.base) (globalGet buffer.top) wb next.inputWidth next.entry
                                       ]

                            _ ->
                                []
                       )
                )

        barrier buffer wb how =
            case how of
                SortedBy keys ->
                    -- a sort by each key, the least first: each keeps the order the one before left
                    Seq (List.map (\key -> Seq [ globalGet buffer.base, globalGet buffer.top, i32 wb, i32 (8 * key), call m.sort ]) (List.reverse keys))

                Backwards ->
                    Seq [ globalGet buffer.base, globalGet buffer.top, i32 wb, call m.reverse ]

                Reduced function _ ->
                    call function
    in
    { params = []
    , results = [ I32 ]
    , locals = [ ( cur, I32 ) ]
    , code = List.map2 finish m.parts (tails m.parts) ++ [ globalGet m.outPointer ]
    }


{-| push(a0, …): a token into the first section.
-}
push : Places -> Function
push m =
    { params = List.repeat m.inputWidth F64
    , results = [ I32 ]
    , locals = []
    , code = arguments m.inputWidth ++ [ call (firstEntry m), globalGet m.outPointer ]
    }


{-| pushAll(n): the n tokens the host left in the input buffer, into the
first section.
-}
pushAll : Places -> Function
pushAll m =
    let
        ( last, cur ) =
            ( ByName "end", ByName "cur" )

        wb =
            8 * m.inputWidth
    in
    { params = [ I32 ]
    , results = [ I32 ]
    , locals = [ ( last, I32 ), ( cur, I32 ) ]
    , code =
        [ Seq [ get (Arg 0), i32 wb, i32Mul, i32 m.inBase, i32Add, set last ]
        , stream cur (i32 m.inBase) (get last) wb m.inputWidth (firstEntry m)
        , globalGet m.outPointer
        ]
    }


firstEntry : Places -> Int
firstEntry m =
    Maybe.withDefault 0 (Maybe.map .entry (List.head m.parts))


{-| The tokens from one address to another, `stride` bytes apart: the first
`width` numbers of each handed to a function.
-}
stream : Local -> Code -> Code -> Int -> Int -> Int -> Code
stream cur from to stride width function =
    forRange cur
        from
        to
        (i32 stride)
        (List.map (\i -> Seq [ get cur, loadF64 (8 * i) ]) (List.range 0 (width - 1)) ++ [ call function ])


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


{-| A kernel's function for a token: its body, in the kernel's shape.

Straight through, the token is read from the function's parameters. A
kernel that feeds itself reads it from locals instead, since a tail feed
writes the next token over them. With a worklist, the token is put on the
list and taken off again; then the body runs, and at the bottom the next
token is taken off, until the list is empty. That goes depth first, as
the JavaScript does. A kernel whose feeds are all tail feeds loops over
its one token with no list.

-}
kernelBody : Slot -> Function
kernelBody slot =
    let
        w =
            slot.stage.kernel.inputWidth

        each make =
            List.map make (List.range 0 (w - 1))

        token i =
            ByName ("token " ++ String.fromInt i)

        input i =
            if slot.shape == Straight then
                Arg i

            else
                token i

        body =
            statements slot (slotsOf slot (\i -> get (input i))) input 0 "" slot.stage.kernel.body

        pop =
            Seq
                (Seq [ globalGet slot.stackPointer, i32 (8 * w), i32Sub, globalSet slot.stackPointer ]
                    :: each (\i -> Seq [ globalGet slot.stackPointer, loadF64 (8 * i), set (token i) ])
                )
    in
    { params = List.repeat w F64
    , results = []
    , locals = []
    , code =
        case slot.shape of
            Straight ->
                body

            Loop ->
                List.concat
                    [ each (\i -> Seq [ get (Arg i), set (token i) ])
                    , [ block, loop ]
                    , body
                    , [ br 1, Binary.end, Binary.end ]
                    ]

            Worklist ->
                List.concat
                    [ [ append slot.stackPointer (arguments w)
                      , pop
                      , block
                      , loop
                      ]
                    , body
                    , [ Seq [ globalGet slot.stackPointer, i32 slot.stackBase, i32GtU, i32Eqz, brIf 1 ]
                      , pop
                      , br 0
                      , Binary.end
                      , Binary.end
                      ]
                    ]
    }


{-| A kernel's function for the end of the stream. There is no token then.
-}
kernelFlush : Slot -> Function
kernelFlush slot =
    { params = []
    , results = []
    , locals = []
    , code = statements slot (slotsOf slot (\_ -> unreachable)) Arg 0 "" slot.stage.kernel.flush
    }


{-| A kernel's slots: its arguments and its state are globals, and a Nile
local is a local of the function, by its name.
-}
slotsOf : Slot -> (Int -> Code) -> Slots
slotsOf slot input =
    { param = \i -> globalGet (slot.args + i)
    , state = \i -> globalGet (slot.state + i)
    , input = input
    , local = \name -> ByName ("nile " ++ name)
    }


{-| Statements, in order. `input` says which local holds each number of
the token, for a tail feed to write; `depth` is how many `if`s the
statements are inside, which is how far a tail feed must jump to reach the
loop round the body; and `at` is where the statements stand in the body,
which gives each tail feed locals no other has.
-}
statements : Slot -> Slots -> (Int -> Local) -> Int -> String -> List Stmt -> List Code
statements slot slots input depth at stmts =
    List.indexedMap (\i st -> statement slot slots input depth (at ++ "." ++ String.fromInt i) st) stmts


statement : Slot -> Slots -> (Int -> Local) -> Int -> String -> Stmt -> Code
statement slot slots input depth at st =
    let
        number =
            Expression.number slots
    in
    case st of
        Let name e ->
            Seq [ number e, set (slots.local name) ]

        Assign name e ->
            Seq [ number e, set (slots.local name) ]

        SetState index e ->
            Seq [ number e, globalSet (slot.state + index) ]

        Emit values ->
            Seq (List.map number values ++ [ call slot.next ])

        Feed values ->
            -- onto the worklist; a list that is full stops the module
            Seq
                [ append slot.stackPointer (List.map number values)
                , ifThen [ globalGet slot.stackPointer, i32 slot.stackEnd, i32GtU ] [ unreachable ]
                ]

        TailFeed values ->
            -- the new token worked out whole (its numbers read the old one's), then put in the old one's place, and round again
            let
                waiting i =
                    ByName ("next" ++ at ++ " " ++ String.fromInt i)
            in
            Seq
                [ Seq (List.indexedMap (\i value -> Seq [ number value, set (waiting i) ]) values)
                , Seq (List.indexedMap (\i _ -> Seq [ get (waiting i), set (input i) ]) values)
                , br depth
                ]

        If cond then_ else_ ->
            let
                inside branch =
                    statements slot slots input (depth + 1) (at ++ branch)
            in
            if List.isEmpty else_ then
                ifThen [ Expression.truth slots cond ] (inside "t" then_)

            else
                ifElse [ Expression.truth slots cond ] (inside "t" then_) (inside "e" else_)

        Forward _ ->
            -- a mid-stream ⇒ is compiled away before a kernel is done
            Seq []



-- HELPERS


{-| Each item placed in order, each taking what the one before left free.
-}
mapThrough : (a -> s -> ( b, s )) -> List a -> s -> ( List b, s )
mapThrough f items start =
    List.foldl
        (\item ( done, state ) ->
            let
                ( made, next ) =
                    f item state
            in
            ( made :: done, next )
        )
        ( [], start )
        items
        |> Tuple.mapFirst List.reverse


{-| Things by number, in the order of their numbers.
-}
inOrder : List ( Int, a ) -> List a
inOrder items =
    List.map Tuple.second (List.sortBy Tuple.first items)


{-| For each item of a list, the items after it.
-}
tails : List a -> List (List a)
tails items =
    case items of
        [] ->
            []

        _ :: rest ->
            rest :: tails rest

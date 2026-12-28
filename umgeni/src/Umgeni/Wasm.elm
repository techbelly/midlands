module Umgeni.Wasm exposing (Layout, Pipeline, compilePipeline, crosses, inWasm)

import Umgeni.Ir exposing (FusedStage, Run(..), Stage(..), Statement(..))
import Umgeni.Lists as Lists exposing (mapThrough)
import Umgeni.Pass.Tail as Tail exposing (Looping(..))
import Umgeni.Wasm.Binary as Binary exposing (..)
import Umgeni.Wasm.Expression as Expression exposing (Slots)
import Umgeni.Wasm.Reduce as Reduce
import Umgeni.Wasm.Reverse as Reverse
import Umgeni.Wasm.Sort as Sort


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


{-| Whether a token so wide can be handed to a kernel: a function may have 1,000 parameters.
-}
crosses : Int -> Bool
crosses tokenWidth =
    tokenWidth <= 1000


{-| The runs (each of them `inWasm`) as a module: its bytes, and where its buffers are.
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


{-| A run of kernels, and the whole-stream stages (barriers) done to what they leave.
-}
type alias Section =
    { stages : List FusedStage
    , inputWidth : Int
    , outputWidth : Int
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


type alias Partition =
    { filling : Section
    , filled : List Section
    , width : Int
    }


noKernels : Int -> Section
noKernels width =
    { stages = [], inputWidth = width, outputWidth = width, barriers = [] }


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


{-| From outBase, addresses (and pages); from outPointer, globals' numbers; from ensure, functions'.
-}
type alias Places =
    { parts : List Part
    , inputWidth : Int
    , outputWidth : Int
    , outBase : Int
    , outLimit : Int
    , inBase : Int
    , heapStart : Int
    , pages : Int
    , outPointer : Int
    , heap : Int
    , limit : Int
    , ensure : Int
    , sort : Int
    , reverse : Int
    , init : Int
    , end : Int
    , push : Int
    , pushAll : Int
    }


{-| A section's place; entry and emit are functions' numbers, and the last section has no `out`.
-}
type alias Part =
    { inputWidth : Int
    , outputWidth : Int
    , slots : List Slot
    , entry : Int
    , emit : Int
    , out : Maybe Buffer
    }


{-| A kernel's place: its worklist's memory, and the numbers of its globals and its functions.
-}
type alias Slot =
    { stage : FusedStage
    , looping : Looping
    , stackBase : Int
    , stackEnd : Int
    , stackPointer : Int
    , args : Int
    , state : Int
    , body : Int
    , flush : Int
    , next : Int
    }


{-| A buffer on the heap: base and top are the globals that hold where it starts and is filled to.
-}
type alias Buffer =
    { base : Int
    , top : Int
    , barriers : List Barrier
    }


{-| What is done to a buffer at the end of the stream; Reduced carries its function's number.
-}
type Barrier
    = SortedBy (List Int)
    | Backwards
    | Reduced Int Reduce.Reduction


{-| The next function's number, the next global's, and the first byte of memory not yet given.
-}
type alias Free =
    { function : Int
    , global : Int
    , memory : Int
    }


page : Int
page =
    65536


outTokens : Int
outTokens =
    256


inTokens : Int
inTokens =
    256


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


{-| Each kernel's `>>` calls the kernel after it; the last calls the section's emit.
-}
chain : Int -> List Slot -> List Slot
chain emit slots =
    List.map2 (\slot next -> { slot | next = next }) slots (List.drop 1 (List.map .body slots) ++ [ emit ])


placeBarrier : Stage -> Free -> ( List Barrier, Free )
placeBarrier stage free =
    case stage of
        SortBy keys ->
            ( [ SortedBy keys ], free )

        GroupBy keys _ ->
            ( [ SortedBy keys ], free )

        Reverse ->
            ( [ Backwards ], free )

        ReduceBy width keys fields ->
            ( [ Reduced free.function { width = width, keys = keys, fields = fields } ]
            , { free | function = free.function + 1 }
            )

        _ ->
            ( [], free )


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


reduction : Buffer -> Barrier -> Maybe (Numbered Function)
reduction buffer barrier =
    case barrier of
        Reduced function how ->
            Just (Numbered function (Reduce.reduce how { base = buffer.base, top = buffer.top }))

        _ ->
            Nothing


{-| ensure(bytes): the heap has so many bytes free above it, memory grown if it has not.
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


{-| A buffer opens at the top of the heap: empty, and above everything there so far.
-}
open : Places -> Buffer -> Code
open places buffer =
    Seq [ globalGet places.heap, globalSet buffer.base, globalGet places.heap, globalSet buffer.top ]


{-| end(): each section finished in turn; it gives back how far the output buffer is filled.
-}
endOfStream : Places -> Function
endOfStream places =
    { params = []
    , results = [ I32 ]
    , locals = [ ( cursor, I32 ) ]
    , code = List.map2 (finish places) places.parts (tails places.parts) ++ [ globalGet places.outPointer ]
    }


cursor : Local
cursor =
    ByName "cursor"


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


{-| What is in a section's buffer, sorted, reversed or reduced, then read out to the next section.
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
            Seq (List.map (\key -> Seq (wholeBuffer ++ [ i32 (8 * key), call places.sort ])) (List.reverse keys))

        Backwards ->
            Seq (wholeBuffer ++ [ call places.reverse ])

        Reduced function _ ->
            call function


push : Places -> Function
push places =
    { params = List.repeat places.inputWidth F64
    , results = [ I32 ]
    , locals = []
    , code = arguments places.inputWidth ++ [ call (firstEntry places), globalGet places.outPointer ]
    }


{-| pushAll(n): the n tokens the host left in the input buffer, into the first section.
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


{-| The tokens between two addresses, `stride` bytes apart, each handed to the function `into`.
-}
stream : { from : Code, to : Code, stride : Int, width : Int, into : Int } -> Code
stream { from, to, stride, width, into } =
    forRange { local = cursor, from = from, to = to, step = i32 stride }
        (List.map (\i -> Seq [ get cursor, loadF64 (8 * i) ]) (List.range 0 (width - 1)) ++ [ call into ])


{-| A token's numbers stored at the address a global holds, and the global moved past them.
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


roundOneToken : Slot -> List Code
roundOneToken slot =
    List.concat
        [ List.indexedMap (\i argument -> Seq [ argument, set (token i) ]) (arguments slot.stage.kernel.inputWidth)
        , [ block, loop ]
        , body slot
        , [ br 1, Binary.end, Binary.end ]
        ]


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


{-| How an expression reads a kernel's slots, the token read as said.
-}
reading : Slot -> (Int -> Code) -> Slots
reading slot input =
    { param = \i -> globalGet (slot.args + i)
    , state = \i -> globalGet (slot.state + i)
    , input = input
    , local = \name -> ByName ("nile " ++ name)
    }


{-| Around a statement: `ifsAround`, how far a tail feed must jump; `path`, which statement it is.
-}
type alias Surroundings =
    { slot : Slot
    , reads : Slots
    , ifsAround : Int
    , path : String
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
            Seq []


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


type alias Numbered a =
    { number : Int
    , item : a
    }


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

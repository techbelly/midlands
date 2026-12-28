module Umgeni.Concrete exposing
    ( KernelInfo
    , Library
    , Numbers
    , Ran
    , Token
    , byStreams
    , kernels
    , load
    , reals
    , run
    )

{-| Nile's meaning read with numbers: an interpreter.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Mooi exposing (M, Value(..), fn0, fn1, succeed)
import Mooi.Data as Data
import Mooi.Prelude
import Nile.Ast as A
import Umgeni.Elaborate as Elaborate exposing (Wanted(..))
import Umgeni.Meaning as Meaning exposing (Cell, Domain, Meaning)
import Umgeni.Results as Results
import Umgeni.Scalar as Scalar
import Umgeni.Shape as Shape exposing (ParamGroup, Shape, Stream)


type alias Token =
    List Float


{-| A kind of number, held as mooi values; `read` and `write` say how a token holds them.
-}
type alias Numbers s =
    { num : Float -> Value s
    , bin : String -> Value s -> Value s -> Value s
    , un : String -> Value s -> Value s
    , truth : Value s -> Bool
    , read : Token -> Result String (List (Value s))
    , write : List (Value s) -> Token
    }


reals : Numbers s
reals =
    { num = Num
    , bin = \op a b -> Num ((Scalar.binary op).apply (real a) (real b))
    , un = \op a -> Num ((Scalar.unary op).apply (real a))
    , truth = \condition -> real condition /= 0
    , read = \token -> Ok (List.map Num token)
    , write = List.map real
    }


real : Value s -> Float
real value =
    Maybe.withDefault (0 / 0) (Data.number value)


{-| A kernel's state slots and, of the phase in hand, its locals, emits and feeds (latest first).
-}
type Running
    = Running Work


type alias Work =
    { state : Array V
    , cells : Array V
    , out : List (List V)
    , fed : List (List V)
    , became : Maybe V
    }


type alias V =
    Value Running


idle : Mooi.St Running
idle =
    { host = Running { state = Array.empty, cells = Array.empty, out = [], fed = [], became = Nothing }
    , once = Dict.empty
    }


domain : Numbers Running -> Domain Running
domain numbers =
    let
        choose condition then_ else_ =
            if numbers.truth condition then
                then_

            else
                else_
    in
    { num = numbers.num
    , bin = numbers.bin
    , un = numbers.un
    , select = choose
    , share = \_ value -> succeed value
    , cell = \_ initial -> newCell initial
    , branch = choose
    , emit = \values -> change (\work -> { work | out = values :: work.out })
    , feed = \values -> change (\work -> { work | fed = values :: work.fed })
    , state = stateSlot
    , forward = \stages -> change (\work -> { work | became = Just stages })
    }


newCell : V -> M Running (Cell Running)
newCell initial store =
    let
        (Running work) =
            store.host
    in
    Ok ( cellAt (Array.length work.cells), mapWork (\now -> { now | cells = Array.push initial now.cells }) store )


cellAt : Int -> Cell Running
cellAt index =
    { get = look (\work -> slot index work.cells)
    , set = \value -> change (\work -> { work | cells = Array.set index value work.cells })
    }


stateSlot : Int -> Cell Running
stateSlot index =
    { get = look (\work -> slot index work.state)
    , set = \value -> change (\work -> { work | state = Array.set index value work.state })
    }


look : (Work -> a) -> M Running a
look read store =
    let
        (Running work) =
            store.host
    in
    Ok ( read work, store )


change : (Work -> Work) -> M Running ()
change update store =
    Ok ( (), mapWork update store )


mapWork : (Work -> Work) -> Mooi.St Running -> Mooi.St Running
mapWork update store =
    let
        (Running work) =
            store.host
    in
    { store | host = Running (update work) }


slot : Int -> Array V -> V
slot index slots =
    Maybe.withDefault Null (Array.get index slots)


type alias Library =
    { numbers : Numbers Running
    , meaning : Meaning Running
    , kernels : Dict String Kernel
    }


type alias Kernel =
    { syntax : V
    , params : List ParamGroup
    , stream : Stream
    }


load : Numbers Running -> Elaborate.Sources -> List A.Module -> Result String Library
load numbers sources modules =
    Elaborate.contexts sources EveryKernel modules
        |> Result.andThen
            (\found ->
                Meaning.load { syntax = sources.syntax, values = sources.values, nile = sources.nile } found.program (domain numbers)
                    |> Result.map
                        (\meaning -> { numbers = numbers, meaning = meaning, kernels = kernelsByName found.kernels })
            )


kernelsByName : List Elaborate.Context -> Dict String Kernel
kernelsByName contexts =
    let
        kernel context =
            { syntax = Mooi.plain context.kernel, params = context.params, stream = context.stream }
    in
    Dict.fromList (List.map (\context -> ( context.name, kernel context )) contexts)


type alias KernelInfo =
    { name : String
    , paramWidth : Int
    , inputWidth : Int
    , outputWidth : Int
    }


kernels : Elaborate.Sources -> Wanted -> List A.Module -> Result String (List KernelInfo)
kernels sources wanted modules =
    Elaborate.contexts sources wanted modules
        |> Result.map (\found -> List.map kernelInfo found.kernels)


kernelInfo : Elaborate.Context -> KernelInfo
kernelInfo context =
    { name = context.name
    , paramWidth = Shape.paramWidth context.params
    , inputWidth = Shape.width context.stream.input
    , outputWidth = Shape.width context.stream.output
    }


{-| A kernel started: what the equations made of it, and everything it has between phases.
-}
type alias Machine =
    { kernel : Meaning.Kernel Running
    , input : Shape
    , store : Mooi.St Running
    }


{-| How a phase came out: what it emitted and fed back, in the order it said them.
-}
type alias Outcome =
    { out : List (List V)
    , fed : List (List V)
    , became : Maybe V
    , machine : Machine
    }


start : Library -> String -> List V -> Result String Machine
start library name params =
    case Dict.get name library.kernels of
        Nothing ->
            Err ("there is no kernel '" ++ name ++ "' to run")

        Just kernel ->
            let
                wanted =
                    Shape.paramWidth kernel.params

                given =
                    List.length params
            in
            if given < wanted then
                Err
                    ("'"
                        ++ name
                        ++ "' takes "
                        ++ String.fromInt wanted
                        ++ " numbers as its parameters, and was given "
                        ++ String.fromInt given
                    )

            else
                Result.mapError (complaint name) (newMachine library kernel params)


newMachine : Library -> Kernel -> List V -> Result Mooi.Error Machine
newMachine library kernel params =
    let
        bound =
            Shape.paramEnv kernel.params (\shape at -> Shape.fromScalars shape (List.drop at params))
    in
    Meaning.kernel library.meaning { kernel = kernel.syntax, params = bound, stream = kernel.stream } idle
        |> Result.map
            (\( made, store ) ->
                { kernel = made
                , input = kernel.stream.input
                , store = mapWork (\work -> { work | state = Array.fromList made.initial }) store
                }
            )


phase : V -> V -> Machine -> Result Mooi.Error Outcome
phase function argument machine =
    let
        nothingSaid work =
            { work | cells = Array.empty, out = [], fed = [], became = Nothing }
    in
    Mooi.apply function argument (mapWork nothingSaid machine.store)
        |> Result.map
            (\( _, store ) ->
                let
                    (Running work) =
                        store.host
                in
                { out = List.reverse work.out
                , fed = List.reverse work.fed
                , became = work.became
                , machine = { machine | store = store }
                }
            )


complaint : String -> Mooi.Error -> String
complaint name why =
    case why of
        Mooi.Refused reason ->
            "'" ++ name ++ "': " ++ reason

        Mooi.Broken reason ->
            "'" ++ name ++ "' is broken: " ++ reason


{-| The stream a kernel made, and the most tokens ever waiting (fed back and not yet taken).
-}
type alias Ran =
    { output : List Token
    , mostWaiting : Int
    }


{-| A kernel given its parameters (as a token holds them) and a whole stream: the stream it makes.
-}
run : Library -> String -> Token -> List Token -> Result String Ran
run library name params input =
    library.numbers.read params
        |> Result.andThen (start library name)
        |> Result.andThen (\machine -> Result.mapError (complaint name) (over library machine input))


over : Library -> Machine -> List Token -> Result Mooi.Error Ran
over library machine input =
    phase machine.kernel.prologue Null machine
        |> Result.andThen (afterPrologue library input)


afterPrologue : Library -> List Token -> Outcome -> Result Mooi.Error Ran
afterPrologue library input outcome =
    let
        emitted =
            written library outcome.out

        fedBack =
            List.reverse outcome.fed

        beginning waiting arriving =
            steps library outcome.machine { waiting = waiting, arriving = arriving, out = List.reverse emitted, most = 0 }
    in
    case ( outcome.became, input ) of
        ( Just stages, _ ) ->
            become library stages { emitted = emitted, toCome = input ++ written library fedBack, mostWaiting = 0 }

        ( Nothing, first :: rest ) ->
            taken library first |> Result.andThen (\token -> beginning (token :: fedBack) rest)

        ( Nothing, [] ) ->
            beginning fedBack []


{-| A stream part way through a kernel: `waiting` is next to be taken first, `out` latest first.
-}
type alias Passing =
    { waiting : List (List V)
    , arriving : List Token
    , out : List Token
    , most : Int
    }


type Step
    = Going Machine Passing
    | Done Ran


steps : Library -> Machine -> Passing -> Result Mooi.Error Ran
steps library machine passing =
    case step library machine passing of
        Ok (Going after next) ->
            steps library after next

        Ok (Done ran) ->
            Ok ran

        Err why ->
            Err why


step : Library -> Machine -> Passing -> Result Mooi.Error Step
step library machine passing =
    case ( passing.waiting, passing.arriving ) of
        ( token :: waiting, _ ) ->
            phase machine.kernel.step (Shape.fromScalars machine.input token) machine
                |> Result.andThen (afterToken library { passing | waiting = waiting })

        ( [], token :: rest ) ->
            taken library token
                |> Result.map (\scalars -> Going machine { passing | waiting = [ scalars ], arriving = rest })

        ( [], [] ) ->
            phase machine.kernel.flush Null machine
                |> Result.andThen (afterFlush library passing)
                |> Result.map Done


afterToken : Library -> Passing -> Outcome -> Result Mooi.Error Step
afterToken library passing outcome =
    let
        out =
            List.reverse (written library outcome.out) ++ passing.out

        waiting =
            List.reverse outcome.fed ++ passing.waiting

        most =
            max passing.most (List.length passing.waiting)
    in
    case outcome.became of
        Nothing ->
            Ok (Going outcome.machine { passing | waiting = waiting, out = out, most = most })

        Just stages ->
            Result.map Done
                (become library
                    stages
                    { emitted = List.reverse out
                    , toCome = written library waiting ++ passing.arriving
                    , mostWaiting = most
                    }
                )


afterFlush : Library -> Passing -> Outcome -> Result Mooi.Error Ran
afterFlush library passing outcome =
    let
        emitted =
            List.reverse passing.out ++ written library outcome.out
    in
    case outcome.became of
        Nothing ->
            Ok { output = emitted, mostWaiting = passing.most }

        Just stages ->
            become library stages { emitted = emitted, toCome = [], mostWaiting = passing.most }


become : Library -> V -> { emitted : List Token, toCome : List Token, mostWaiting : Int } -> Result Mooi.Error Ran
become library stages stream =
    pipeline library stages stream.toCome
        |> Result.map (\rest -> { output = stream.emitted ++ rest, mostWaiting = stream.mostWaiting })


taken : Library -> Token -> Result Mooi.Error (List V)
taken library token =
    Result.mapError Mooi.Refused (library.numbers.read token)


written : Library -> List (List V) -> List Token
written library tokens =
    List.map library.numbers.write tokens


pipeline : Library -> V -> List Token -> Result Mooi.Error (List Token)
pipeline library stages tokens =
    case stages of
        List list ->
            Results.fold (stageOver library) tokens list

        _ ->
            Err (Mooi.Broken "a ⇒ gave something that is not a list of stages")


stageOver : Library -> V -> List Token -> Result Mooi.Error (List Token)
stageOver library stage tokens =
    case ( stage, named stage ) of
        ( Null, _ ) ->
            Ok tokens

        ( _, Just call ) ->
            start library call.name call.args
                |> Result.mapError (\why -> Mooi.Refused ("⇒ to " ++ why))
                |> Result.andThen (\machine -> over library machine tokens)
                |> Result.map .output

        ( _, Nothing ) ->
            Err (Mooi.Broken "a stage of a ⇒ is neither a process nor (→)")


{-| A stage as the equations say it: a process's name and its arguments.
-}
named : Value s -> Maybe { name : String, args : List (Value s) }
named stage =
    case ( Data.field "name" stage, Data.field "args" stage ) of
        ( Str name, List args ) ->
            Just { name = name, args = args }

        _ ->
            Nothing


{-| What `run` makes of a stream, by streams.mooi (given first): its check, for short streams.
-}
byStreams : String -> Library -> String -> Token -> List Token -> Result String (List Token)
byStreams equations library name params input =
    let
        program =
            Mooi.load equations (Dict.insert "start" (fn1 (startAsValue library)) Mooi.Prelude.prelude)

        root =
            library.numbers.read params
                |> Result.map (\scalars -> Data.record [ ( "name", Str name ), ( "args", List (List.map Mooi.plain scalars) ) ])

        stream =
            Results.traverse (\token -> Result.map tokenValue (library.numbers.read token)) input
    in
    Result.map3 (processAsked library) program root stream
        |> Result.andThen (\asked -> Result.mapError (complaint name) (fromNoneStarted asked))
        |> Result.andThen (streamMade library)


processAsked : Library -> Mooi.Program Machines -> Value Machines -> List (Value Machines) -> M Machines (Value Machines)
processAsked library program root stream =
    startAsValue library root
        |> Mooi.andThen (\machine -> Mooi.callNamed program "process" [ machine, List stream ])


fromNoneStarted : M Machines a -> Result Mooi.Error a
fromNoneStarted action =
    Result.map Tuple.first (action { host = Machines Dict.empty, once = Dict.empty })


streamMade : Library -> Value Machines -> Result String (List Token)
streamMade library made =
    case made of
        List out ->
            Ok (List.map (\token -> library.numbers.write (asScalars token)) out)

        _ ->
            Err "streams.mooi gave something that is not a stream"


type Machines
    = Machines (Dict Int Machine)


{-| A stage ({name, args}) started, as streams.mooi wants one: its `prologue`, `step` and `flush`.
-}
startAsValue : Library -> Value Machines -> M Machines (Value Machines)
startAsValue library stage =
    case named stage of
        Nothing ->
            Mooi.broken "start was given something that is not a stage"

        Just call ->
            case start library call.name (List.map Mooi.plain call.args) of
                Err why ->
                    Mooi.refuse ("⇒ to " ++ why)

                Ok machine ->
                    started machine


started : Machine -> M Machines (Value Machines)
started machine store =
    let
        (Machines running) =
            store.host

        id =
            Dict.size running

        token value =
            Shape.fromScalars machine.input (asScalars value)
    in
    Ok
        ( Data.record
            [ ( "prologue", fn0 (phaseOf id .prologue Null) )
            , ( "step", fn1 (\value -> phaseOf id .step (token value)) )
            , ( "flush", fn0 (phaseOf id .flush Null) )
            ]
        , { store | host = Machines (Dict.insert id machine running) }
        )


phaseOf : Int -> (Meaning.Kernel Running -> V) -> V -> M Machines (Value Machines)
phaseOf id which argument store =
    let
        (Machines running) =
            store.host
    in
    case Dict.get id running of
        Nothing ->
            Err (Mooi.Broken "a kernel that was never started was asked to run")

        Just machine ->
            phase (which machine.kernel) argument machine
                |> Result.map
                    (\outcome ->
                        ( Data.record
                            [ ( "out", List (List.map tokenValue outcome.out) )
                            , ( "fed", List (List.map tokenValue outcome.fed) )
                            , ( "became", Maybe.withDefault Null (Maybe.map Mooi.plain outcome.became) )
                            ]
                        , { store | host = Machines (Dict.insert id outcome.machine running) }
                        )
                    )


tokenValue : List V -> Value Machines
tokenValue scalars =
    List (List.map Mooi.plain scalars)


asScalars : Value Machines -> List V
asScalars token =
    List.map Mooi.plain (Maybe.withDefault [] (Data.items token))

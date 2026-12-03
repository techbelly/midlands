module Umgeni.Concrete exposing
    ( Numbers, Token, reals
    , Library, load, KernelInfo, kernels
    , Ran, run, byStreams
    )

{-| Nile's meaning read with numbers: an interpreter.

What a kernel means is said once, as equations (nile.mooi), and the
equations leave open what a number is and what it is to emit a token
(Umgeni.Meaning says how). The compiler answers with symbols, and what is
left over is code. Here the answers are the plain ones. A number is a
number. To add is to add. `>>` puts a token on the output, `<<` puts one
back to be taken next, and a state variable is a slot that is read and
written. Nothing is compiled: the equations are run for every token.

It is slow, and it is what the compiler is held to. The two read the same
equations, so a kernel run here and the same kernel compiled must give the
same stream to the last bit, and the tests ask that of every kernel.

"Numbers" is a little wider than the reals. Any kind of number will do
that can say what arithmetic is, when it counts as true, and how it lies
in a token (`Numbers`). On dual numbers (Umgeni.Dual) the same equations
give every output with its derivatives.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Mooi exposing (M, Value(..), fn0, fn1, succeed)
import Mooi.Data as Data
import Mooi.Prelude
import Nile.Ast as A
import Umgeni.Elaborate as Elaborate
import Umgeni.Meaning as Meaning exposing (Domain, Meaning)
import Umgeni.Results as Results
import Umgeni.Scalar as Scalar
import Umgeni.Shape as Shape exposing (ParamGroup, Shape, Stream)



-- NUMBERS


{-| A token as a host has it: so many numbers.
-}
type alias Token =
    List Float


{-| A kind of number, each held as a mooi value so that the equations can
pass it about. `read` and `write` say how a token holds numbers of this
kind.
-}
type alias Numbers s =
    { num : Float -> Value s
    , bin : String -> Value s -> Value s -> Value s
    , un : String -> Value s -> Value s
    , truth : Value s -> Bool
    , read : Token -> Result String (List (Value s))
    , write : List (Value s) -> Token
    }


{-| The reals: a token's numbers are themselves.
-}
reals : Numbers s
reals =
    { num = Num
    , bin = \op a b -> Num ((Scalar.binary op).apply (real a) (real b))
    , un = \op a -> Num ((Scalar.unary op).apply (real a))
    , truth = \c -> real c /= 0
    , read = \token -> Ok (List.map Num token)
    , write = List.map real
    }


real : Value s -> Float
real v =
    case v of
        Num n ->
            n

        _ ->
            0 / 0



-- THE DOMAIN


{-| What a kernel has while it runs: its state slots, kept from token to
token; and, of the phase in hand (the prologue, one token's step, or the
flush), the locals it has assigned, the tokens it has emitted and fed back
(latest first), and the stages it became, if it met a `⇒`.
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
    { host = Running { state = Array.empty, cells = Array.empty, out = [], fed = [], became = Nothing }, once = Dict.empty }


{-| Each of the domain's questions, answered plainly.
-}
domain : Numbers Running -> Domain Running
domain numbers =
    { num = numbers.num
    , bin = numbers.bin
    , un = numbers.un
    , select =
        \condition then_ else_ ->
            if numbers.truth condition then
                then_

            else
                else_
    , share = \_ value -> succeed value
    , cell =
        \_ initial ->
            \st ->
                let
                    (Running work) =
                        st.host

                    index =
                        Array.length work.cells
                in
                Ok
                    ( { get = look (\now -> slot index now.cells)
                      , set = \value -> change (\now -> { now | cells = Array.set index value now.cells })
                      }
                    , { st | host = Running { work | cells = Array.push initial work.cells } }
                    )
    , branch =
        \condition then_ else_ ->
            if numbers.truth condition then
                then_

            else
                else_
    , emit = \values -> change (\now -> { now | out = values :: now.out })
    , feed = \values -> change (\now -> { now | fed = values :: now.fed })
    , state =
        \index ->
            { get = look (\now -> slot index now.state)
            , set = \value -> change (\now -> { now | state = Array.set index value now.state })
            }
    , forward = \stages -> change (\now -> { now | became = Just stages })
    }


look : (Work -> a) -> M Running a
look at st =
    let
        (Running work) =
            st.host
    in
    Ok ( at work, st )


change : (Work -> Work) -> M Running ()
change to st =
    let
        (Running work) =
            st.host
    in
    Ok ( (), { st | host = Running (to work) } )


slot : Int -> Array V -> V
slot index slots =
    Maybe.withDefault Null (Array.get index slots)



-- A LIBRARY, READY TO RUN


{-| A program's kernels, and Nile's meaning loaded for it with a kind of
number.
-}
type alias Library =
    { numbers : Numbers Running
    , meaning : Meaning Running
    , kernels : Dict String Kernel
    }


{-| A kernel as the equations take it: its syntax (with the sugar written
out), its parameters and its stream types.
-}
type alias Kernel =
    { syntax : V
    , params : List ParamGroup
    , stream : Stream
    }


load : Numbers Running -> Elaborate.Sources -> List A.Module -> Result String Library
load numbers sources modules =
    Elaborate.contexts sources True modules
        |> Result.andThen
            (\found ->
                Meaning.load { values = sources.values, nile = sources.nile } found.program (domain numbers)
                    |> Result.map
                        (\meaning ->
                            { numbers = numbers
                            , meaning = meaning
                            , kernels = Dict.fromList (List.map (\context -> ( context.name, { syntax = Mooi.plain context.kernel, params = context.params, stream = context.stream } )) found.kernels)
                            }
                        )
            )


{-| A kernel by name, with how many numbers its parameters and its tokens
are.
-}
type alias KernelInfo =
    { name : String
    , paramWidth : Int
    , inputWidth : Int
    , outputWidth : Int
    }


{-| A program's kernels, in the order declared. `everything` asks for the
processes with a `⇒` mid-stream too, and for those that only emit and then
pass their input on.
-}
kernels : Elaborate.Sources -> Bool -> List A.Module -> Result String (List KernelInfo)
kernels sources everything modules =
    Elaborate.contexts sources everything modules
        |> Result.map
            (\found ->
                List.map
                    (\context ->
                        { name = context.name
                        , paramWidth = Shape.paramWidth context.params
                        , inputWidth = Shape.width context.stream.input
                        , outputWidth = Shape.width context.stream.output
                        }
                    )
                    found.kernels
            )



-- ONE KERNEL, RUNNING


{-| A kernel started: what the equations made of it (three functions, to
be called for what they do), and everything it has, between phases.
-}
type alias Machine =
    { kernel : Meaning.Kernel Running
    , input : Shape
    , st : Mooi.St Running
    }


{-| What a phase did: the tokens it emitted and those it fed back, in the
order it said them, and the stages it became, if it met a `⇒`. And the
kernel as the phase left it.
-}
type alias Did =
    { out : List (List V)
    , fed : List (List V)
    , became : Maybe V
    , machine : Machine
    }


{-| A kernel with its parameters given. The equations are asked what the
kernel is; its state starts as they say.
-}
start : Library -> String -> List V -> Result String Machine
start library name params =
    case Dict.get name library.kernels of
        Nothing ->
            Err ("there is no kernel '" ++ name ++ "' to run")

        Just kernel ->
            if List.length params < Shape.paramWidth kernel.params then
                Err ("'" ++ name ++ "' takes " ++ String.fromInt (Shape.paramWidth kernel.params) ++ " numbers as its parameters, and was given " ++ String.fromInt (List.length params))

            else
                let
                    bound =
                        Shape.paramEnv kernel.params (\shape at -> Shape.fromScalars shape (List.drop at params))
                in
                Meaning.kernel library.meaning { kernel = kernel.syntax, params = bound, stream = kernel.stream } idle
                    |> Result.mapError (complaint name)
                    |> Result.map (\( made, st ) -> { kernel = made, input = kernel.stream.input, st = working (\work -> { work | state = Array.fromList made.initial }) st })


working : (Work -> Work) -> Mooi.St Running -> Mooi.St Running
working to st =
    let
        (Running work) =
            st.host
    in
    { st | host = Running (to work) }


{-| One of a kernel's three functions, called. What it emitted, fed back
and became is gathered as it runs and handed over when it is done; the
state it leaves is the machine's from then on.
-}
phase : V -> V -> Machine -> Result Mooi.Error Did
phase function argument machine =
    Mooi.apply function argument (working (\work -> { work | cells = Array.empty, out = [], fed = [], became = Nothing }) machine.st)
        |> Result.map
            (\( _, after ) ->
                let
                    (Running work) =
                        after.host
                in
                { out = List.reverse work.out, fed = List.reverse work.fed, became = work.became, machine = { machine | st = after } }
            )


complaint : String -> Mooi.Error -> String
complaint name why =
    case why of
        Mooi.Refused reason ->
            "'" ++ name ++ "': " ++ reason

        Mooi.Broken reason ->
            "'" ++ name ++ "' is broken: " ++ reason



-- A KERNEL OVER A WHOLE STREAM


{-| The stream a kernel made, and the most tokens that were ever waiting
(fed back and not yet taken) while another was being worked on.
-}
type alias Ran =
    { output : List Token
    , mostWaiting : Int
    }


{-| A kernel, given its parameters (as a token holds them) and a whole
stream, and the stream it makes of it.

The prologue is done as the first token arrives. Then each token is taken
and the step done for it. A token fed back (`<<`) waits on a pile, and the
pile is taken from, last fed first, before the next token of the stream.
When there are no more, the flush.

A `⇒` mid-stream is taken at its word, as the first Nile runtime took it:
the process becomes the pipeline it names. What it has emitted stands;
everything still waiting, and the rest of the stream, goes to the pipeline;
and the pipeline's output is the rest of this kernel's.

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


{-| What follows a kernel's prologue. If the prologue became a pipeline,
the stream goes to it as it arrives, and what the prologue fed back goes
after it. Otherwise the kernel takes the stream's first token ahead of what
the prologue fed back.
-}
afterPrologue : Library -> List Token -> Did -> Result Mooi.Error Ran
afterPrologue library input did =
    let
        emitted =
            written library did.out

        fedBack =
            List.reverse did.fed

        beginning waiting arriving =
            steps library did.machine { waiting = waiting, arriving = arriving, out = List.reverse emitted, most = 0 }
    in
    case ( did.became, input ) of
        ( Just stages, _ ) ->
            become library stages { emitted = emitted, toCome = input ++ written library fedBack, mostWaiting = 0 }

        ( Nothing, first :: rest ) ->
            taken library first |> Result.andThen (\token -> beginning (token :: fedBack) rest)

        ( Nothing, [] ) ->
            beginning fedBack []


{-| A stream part way through a kernel: the tokens waiting (the next to be
taken first), those yet to arrive, what has come out so far (latest
first), and the most that have waited.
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


{-| One step after another until the stream is done. (The call of itself is
the last thing done, with no `Result.andThen` around it, so that Elm makes
a loop of it: a stream can be long.)
-}
steps : Library -> Machine -> Passing -> Result Mooi.Error Ran
steps library machine passing =
    case step library machine passing of
        Ok (Going after next) ->
            steps library after next

        Ok (Done ran) ->
            Ok ran

        Err why ->
            Err why


{-| A token that is waiting is taken, and the kernel's step done for it. If
none is waiting the next of the stream arrives. If there are no more of
those either, the flush, and that is all.
-}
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


afterToken : Library -> Passing -> Did -> Result Mooi.Error Step
afterToken library passing did =
    let
        out =
            List.reverse (written library did.out) ++ passing.out

        waiting =
            List.reverse did.fed ++ passing.waiting

        most =
            max passing.most (List.length passing.waiting)
    in
    case did.became of
        Nothing ->
            Ok (Going did.machine { passing | waiting = waiting, out = out, most = most })

        Just stages ->
            become library stages { emitted = List.reverse out, toCome = written library waiting ++ passing.arriving, mostWaiting = most }
                |> Result.map Done


afterFlush : Library -> Passing -> Did -> Result Mooi.Error Ran
afterFlush library passing did =
    let
        emitted =
            List.reverse passing.out ++ written library did.out
    in
    case did.became of
        Nothing ->
            Ok { output = emitted, mostWaiting = passing.most }

        Just stages ->
            become library stages { emitted = emitted, toCome = [], mostWaiting = passing.most }


{-| The process became a pipeline. What it has emitted stands, the
pipeline is given everything still to come, and the pipeline's output is
the rest of this process's.
-}
become : Library -> V -> { emitted : List Token, toCome : List Token, mostWaiting : Int } -> Result Mooi.Error Ran
become library stages so =
    pipeline library stages so.toCome
        |> Result.map (\rest -> { output = so.emitted ++ rest, mostWaiting = so.mostWaiting })


taken : Library -> Token -> Result Mooi.Error (List V)
taken library token =
    Result.mapError Mooi.Refused (library.numbers.read token)


written : Library -> List (List V) -> List Token
written library tokens =
    List.map library.numbers.write tokens


{-| The stages of a `⇒`, each given what the one before made. A stage is a
kernel and its arguments, or nothing, for `(→)`, which passes the stream
on.
-}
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


{-| A stage as the equations say it: a process's name and its arguments,
each a number.
-}
named : Value s -> Maybe { name : String, args : List (Value s) }
named stage =
    case ( Data.field "name" stage, Data.field "args" stage ) of
        ( Str name, List args ) ->
            Just { name = name, args = args }

        _ ->
            Nothing



-- THE SAME, AS EQUATIONS SAY IT


{-| What a process does to a whole stream, said again: by streams.mooi,
which is a dozen equations for what `run` above does in Elm. The equations
are given one thing, `start`, which makes of a stage a running kernel
whose prologue, step and flush each say what they did. A stream there is a
list and each token a call deeper, so this is for short streams: it is the
other's check, and no way to run Nile.
-}
byStreams : String -> Library -> String -> Token -> List Token -> Result String (List Token)
byStreams equations library name params input =
    let
        tokens =
            Results.traverse (\token -> Result.map tokenValue (library.numbers.read token)) input

        begin program scalars stream =
            (startAsValue library (Data.record [ ( "name", Str name ), ( "args", List (List.map Mooi.plain scalars) ) ])
                |> Mooi.andThen (\machine -> Mooi.callNamed program "process" [ machine, List stream ])
            )
                { host = Machines Dict.empty, once = Dict.empty }
    in
    Result.map3 begin
        (Mooi.load equations (Dict.insert "start" (fn1 (startAsValue library)) Mooi.Prelude.prelude))
        (library.numbers.read params)
        tokens
        |> Result.andThen (Result.mapError (complaint name))
        |> Result.andThen
            (\( made, _ ) ->
                case made of
                    List out ->
                        Ok (List.map (asScalars >> library.numbers.write) out)

                    _ ->
                        Err "streams.mooi gave something that is not a stream"
            )


{-| The kernels the equations have started, by number. Each keeps its own
state from one phase to the next.
-}
type Machines
    = Machines (Dict Int Machine)


{-| A stage ({name, args}) as a running kernel, the way streams.mooi wants
one: `prologue`, `step` and `flush`, each answering with what it did.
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


{-| A machine kept among those running, and the three functions that run
its phases, for the equations to call.
-}
started : Machine -> M Machines (Value Machines)
started machine st =
    let
        (Machines running) =
            st.host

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
        , { st | host = Machines (Dict.insert id machine running) }
        )


{-| A phase of one of the kernels the equations started, and what it did,
as they read it: {out, fed, became}.
-}
phaseOf : Int -> (Meaning.Kernel Running -> V) -> V -> M Machines (Value Machines)
phaseOf id which argument st =
    let
        (Machines running) =
            st.host
    in
    case Dict.get id running of
        Nothing ->
            Err (Mooi.Broken "a kernel that was never started was asked to run")

        Just machine ->
            phase (which machine.kernel) argument machine
                |> Result.map
                    (\did ->
                        ( Data.record
                            [ ( "out", List (List.map tokenValue did.out) )
                            , ( "fed", List (List.map tokenValue did.fed) )
                            , ( "became", Maybe.withDefault Null (Maybe.map Mooi.plain did.became) )
                            ]
                        , { st | host = Machines (Dict.insert id did.machine running) }
                        )
                    )


{-| A token of this kernel's numbers, as the stream equations hold one.
-}
tokenValue : List V -> Value Machines
tokenValue scalars =
    List (List.map Mooi.plain scalars)


{-| A token of the stream equations, as this kernel's numbers.
-}
asScalars : Value Machines -> List V
asScalars token =
    case token of
        List scalars ->
            List.map Mooi.plain scalars

        _ ->
            []

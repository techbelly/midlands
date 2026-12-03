module Mooi.Trial exposing (Call, run)

{-| mooi by itself: a program, and calls of its definitions, each answered
or complained about. It is what the compiler's `mooi` task runs, and so
what mooi's own tests and anyone trying an example from Node ask.
-}

import Dict exposing (Dict)
import Mooi exposing (Error, M, Program, St, Value(..))
import Mooi.Prelude


{-| A definition's name, and the arguments to give it.
-}
type alias Call =
    { name : String
    , arguments : List (Value Int)
    }


{-| A program's answer to each call, or why it has none.
-}
run : String -> List Call -> Result String (List (Result Error (Value Int)))
run source calls =
    Mooi.load source host
        |> Result.map (\program -> answers program { host = 0, once = Dict.empty } calls)


{-| The calls made in order, each from the state the last left. A call with
no answer leaves the state as it found it, and the rest go on.
-}
answers : Program Int -> St Int -> List Call -> List (Result Error (Value Int))
answers program state calls =
    case calls of
        [] ->
            []

        call :: later ->
            case answer program call state of
                Ok ( value, after ) ->
                    Ok value :: answers program after later

                Err why ->
                    Err why :: answers program state later


answer : Program Int -> Call -> M Int (Value Int)
answer program call =
    Mooi.global program call.name
        |> Mooi.andThen (\definition -> Mooi.call definition call.arguments)


{-| The host a program on trial is given: the prelude, and the three things
mooi's own test supplies (an environment to look names up in and bind them
in, and a counter that ticks). The counter is all the state it keeps.
-}
host : Dict String (Value Int)
host =
    Dict.union Mooi.Prelude.prelude
        (Dict.fromList
            [ ( "lookup", Mooi.pure2 lookup )
            , ( "bind", Mooi.pure3 bind )
            , ( "tick", Mooi.fn0 tick )
            ]
        )


lookup : Value Int -> Value Int -> Value Int
lookup name env =
    case ( name, env ) of
        ( Str key, Rec fields ) ->
            Maybe.withDefault Null (Dict.get key fields)

        _ ->
            Null


bind : Value Int -> Value Int -> Value Int -> Value Int
bind env name value =
    case ( env, name ) of
        ( Rec fields, Str key ) ->
            Rec (Dict.insert key value fields)

        _ ->
            env


tick : M Int (Value Int)
tick state =
    Ok ( Num (toFloat (state.host + 1)), { state | host = state.host + 1 } )

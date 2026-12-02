module Mooi.Trial exposing (Call, run)

{-| mooi by itself: a program, and calls of its definitions, each answered
or complained about. It is what the compiler's `mooi` task runs, and so
what mooi's own tests and anyone trying an example from Node ask.
-}

import Dict exposing (Dict)
import Mooi exposing (Error, Value(..))
import Mooi.Prelude


{-| A definition's name, and the arguments to give it.
-}
type alias Call =
    ( String, List (Value Int) )


{-| The host a program on trial is given: the prelude, and the three things
mooi's own test supplies (an environment to look names up in and bind them
in, and a counter that ticks). The counter is all the state it keeps.
-}
host : Dict String (Value Int)
host =
    Dict.union Mooi.Prelude.prelude
        (Dict.fromList
            [ ( "lookup"
              , Mooi.pure2
                    (\name env ->
                        case ( name, env ) of
                            ( Str n, Rec fields ) ->
                                Maybe.withDefault Null (Dict.get n fields)

                            _ ->
                                Null
                    )
              )
            , ( "bind"
              , Mooi.pure3
                    (\env name value ->
                        case ( env, name ) of
                            ( Rec fields, Str n ) ->
                                Rec (Dict.insert n value fields)

                            _ ->
                                env
                    )
              )
            , ( "tick", Fn 0 [] (\_ st -> Ok ( Num (toFloat (st.host + 1)), { st | host = st.host + 1 } )) )
            ]
        )


{-| The calls made in order, each from the state the last left. A call with
no answer leaves the state as it found it, and the rest go on.
-}
run : String -> List Call -> Result String (List (Result Error (Value Int)))
run source calls =
    Mooi.load source host
        |> Result.map
            (\program ->
                let
                    step ( name, args ) ( st, answers ) =
                        case (Mooi.global program name |> Mooi.andThen (\f -> Mooi.call f args)) st of
                            Ok ( v, st1 ) ->
                                ( st1, Ok v :: answers )

                            Err why ->
                                ( st, Err why :: answers )
                in
                List.foldl step ( { host = 0, once = Dict.empty }, [] ) calls
                    |> Tuple.second
                    |> List.reverse
            )

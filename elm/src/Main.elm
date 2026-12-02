port module Main exposing (main)

{-| The compiler as a program a host can ask things of: a request comes in
on one port and its answer goes out on the other, before the asking
returns.

Nothing is worked out here. A request is read, handed to whoever does the
work, and the answer written.

-}

import Json.Decode as D
import Json.Encode as E
import Mooi exposing (Error(..), Value)
import Mooi.Json
import Mooi.Trial
import Nile.Ast
import Nile.Encode
import Nile.Parse
import Umgeni.Compile exposing (Target(..))
import Umgeni.Elaborate
import Umgeni.Ir
import Umgeni.Run


-- ENTRY POINT


port ask : (D.Value -> msg) -> Sub msg


port answer : E.Value -> Cmd msg


main : Program () () D.Value
main =
    Platform.worker
        { init = \_ -> ( (), Cmd.none )
        , update = \asked _ -> ( (), answer (respond asked) )
        , subscriptions = \_ -> ask identity
        }


respond : D.Value -> E.Value
respond asked =
    D.decodeValue request asked
        |> Result.mapError D.errorToString
        |> Result.andThen run
        |> Result.map encode
        |> result


-- TYPES


type Request
    = RunMooi String (List Mooi.Trial.Call) -- a Mooi program, and calls of its definitions
    | Parse (List String) -- Nile sources
    | Elaborate (List String) Umgeni.Elaborate.Sources -- Nile sources, and the equations that say what Nile means
    | Run (List String) Umgeni.Elaborate.Sources String (List Float) (List Umgeni.Run.Token) -- those, and one of the processes, its parameters and a stream for it
    | Compile (List String) Umgeni.Elaborate.Sources Umgeni.Compile.Options -- Nile sources, the equations, and how to compile


type Answer
    = Called (List (Result Error (Value Int))) -- what each call came to, in the order asked
    | Parsed (List Nile.Ast.Module) -- a syntax tree for each source
    | Elaborated Umgeni.Elaborate.Outcome -- the IR, and what was left out of it
    | Ran (List Umgeni.Run.Token) -- the stream the process made
    | Compiled Umgeni.Compile.Compiled -- the generated code, and what it was generated from


-- LOGIC


run : Request -> Result String Answer
run asked =
    case asked of
        RunMooi source calls ->
            Mooi.Trial.run source calls
                |> Result.map Called

        Parse nile ->
            Nile.Parse.parseProgram nile
                |> Result.map Parsed

        Elaborate nile mooi ->
            Nile.Parse.parseProgram nile
                |> Result.andThen (Umgeni.Elaborate.elaborate mooi)
                |> Result.map Elaborated

        Run nile mooi process params input ->
            Nile.Parse.parseProgram nile
                |> Result.andThen (Umgeni.Elaborate.elaborate mooi)
                |> Result.andThen (\outcome -> Umgeni.Run.run outcome.ir process params input)
                |> Result.map Ran

        Compile nile mooi how ->
            Umgeni.Compile.compile how mooi nile
                |> Result.map Compiled


-- DECODE


request : D.Decoder Request
request =
    D.field "task" D.string
        |> D.andThen
            (\task ->
                case task of
                    "mooi" ->
                        D.map2 RunMooi (D.field "source" D.string) (D.field "calls" (D.list call))

                    "parse" ->
                        D.map Parse sources

                    "elaborate" ->
                        D.map2 Elaborate sources (D.field "mooi" equations)

                    "run" ->
                        D.map5 Run
                            sources
                            (D.field "mooi" equations)
                            (D.field "process" D.string)
                            (D.field "params" (D.list D.float))
                            (D.field "input" (D.list (D.list D.float)))

                    "compile" ->
                        D.map3 Compile sources (D.field "mooi" equations) options

                    _ ->
                        D.fail ("no task '" ++ task ++ "'")
            )


{-| How to compile: each thing as the host says, or as `defaults` has it.
-}
options : D.Decoder Umgeni.Compile.Options
options =
    let
        or default name decoder =
            D.oneOf [ D.at [ "options", name ] decoder, D.succeed default ]

        to =
            Umgeni.Compile.defaults

        target =
            D.string
                |> D.andThen
                    (\name ->
                        case name of
                            "js" ->
                                D.succeed JavaScript

                            "wasm" ->
                                D.succeed WebAssembly

                            _ ->
                                D.fail ("no target '" ++ name ++ "'")
                    )
    in
    D.map7 Umgeni.Compile.Options
        (or to.target "target" target)
        (or to.directions "directions" D.int)
        (or to.fuse "fuse" D.bool)
        (or to.share "cse" D.bool)
        (or to.tail "tail" D.bool)
        (or to.boolCond "boolCond" D.bool)
        (or to.countOps "countOps" D.bool)


sources : D.Decoder (List String)
sources =
    D.field "sources" (D.list D.string)


{-| A call is a name and its arguments, the two in a list.
-}
call : D.Decoder Mooi.Trial.Call
call =
    D.map2 Tuple.pair (D.index 0 D.string) (D.index 1 (D.list Mooi.Json.decoder))


{-| The equations, as text.
-}
equations : D.Decoder Umgeni.Elaborate.Sources
equations =
    D.map4 Umgeni.Elaborate.Sources
        (D.field "values" D.string)
        (D.field "nile" D.string)
        (D.field "sugar" D.string)
        (D.field "pipelines" D.string)


-- ENCODE


encode : Answer -> E.Value
encode said =
    case said of
        Called calls ->
            E.list cameTo calls

        Parsed modules ->
            E.list (\m -> Mooi.Json.encode (Nile.Encode.module_ m)) modules

        Elaborated { ir, unsupported, templates } ->
            E.object
                [ ( "ir", Mooi.Json.encode (Umgeni.Ir.encodeModule ir) )
                , ( "unsupported", E.list refusal unsupported )
                , ( "templates", E.list E.string templates )
                ]

        Ran tokens ->
            E.list (E.list E.float) tokens

        Compiled { source, ir, unsupported, templates, modules } ->
            E.object
                [ ( "source", E.string source )
                , ( "ir", Mooi.Json.encode (Umgeni.Ir.encodeModule ir) )
                , ( "unsupported", E.list refusal unsupported )
                , ( "templates", E.list E.string templates )
                , ( "modules", E.list (\m -> Mooi.Json.encode (Nile.Encode.module_ m)) modules )
                ]


{-| A process that did not compile, and why.
-}
refusal : ( String, String ) -> E.Value
refusal ( name, reason ) =
    E.object [ ( "name", E.string name ), ( "reason", E.string reason ) ]


{-| What one call came to: its value, or why it has none.
-}
cameTo : Result Error (Value Int) -> E.Value
cameTo r =
    case r of
        Ok v ->
            E.object [ ( "value", Mooi.Json.encode v ) ]

        Err (Refused msg) ->
            E.object [ ( "refused", E.string msg ) ]

        Err (Broken msg) ->
            E.object [ ( "broken", E.string msg ) ]


{-| The answer, or why there is none, as the host is told it.
-}
result : Result String E.Value -> E.Value
result r =
    case r of
        Ok v ->
            E.object [ ( "ok", v ) ]

        Err e ->
            E.object [ ( "error", E.string e ) ]

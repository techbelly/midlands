port module Main exposing (main)

import Json.Decode as D
import Json.Encode as E
import Mooi exposing (Error(..), Value)
import Mooi.Json
import Mooi.Trial
import Nile.Ast
import Nile.Encode
import Nile.Parse
import Umgeni.Compile exposing (Target(..))
import Umgeni.Concrete
import Umgeni.Dual.Numbers
import Umgeni.Elaborate
import Umgeni.Gpu.Lower
import Umgeni.Gpu.Sink
import Umgeni.Gpu.Texture
import Umgeni.Gpu.Wire
import Umgeni.Ir
import Umgeni.Ir.Wire
import Umgeni.Run


port ask : (D.Value -> msg) -> Sub msg


port answer : E.Value -> Cmd msg


main : Program () () D.Value
main =
    Platform.worker
        { init = \_ -> ( (), Cmd.none )
        , update = \asked _ -> ( (), answer (respond asked) )
        , subscriptions = \_ -> ask identity
        }


{-| The answer to a request, both plain data; umgeni.mjs takes `respond` from the compiled file by name.
-}
respond : D.Value -> E.Value
respond asked =
    D.decodeValue request asked
        |> Result.mapError D.errorToString
        |> Result.andThen run
        |> Result.map encode
        |> result


type Request
    = RunMooi { source : String, calls : List Mooi.Trial.Call }
    | Parse (List String)
    | Elaborate Texts
    | Run Texts Running
    | Compile Texts Umgeni.Compile.Options
    | Lower Texts Umgeni.Compile.Options (List Lowering)
    | Textures Texts Umgeni.Compile.Options (List String)
    | Interpret Texts Reading (List Interpreting)
    | Kernels Texts Umgeni.Elaborate.Wanted


{-| What most requests start from: Nile sources, and the equations that say what Nile means.
-}
type alias Texts =
    { nile : List String
    , equations : Umgeni.Elaborate.Sources
    }


{-| One of a library's processes to run as its IR stands, with its parameters and a stream for it.
-}
type alias Running =
    { process : String
    , params : List Float
    , input : List Umgeni.Run.Token
    }


{-| How the equations are read: so many directions of derivative, and streams.mooi if a run goes by it.
-}
type alias Reading =
    { directions : Int
    , streams : Maybe String
    }


{-| A kernel to run by the equations, with its parameters and a stream for it as tokens hold them.
-}
type alias Interpreting =
    { process : String
    , params : Umgeni.Concrete.Token
    , input : List Umgeni.Concrete.Token
    , by : By
    }


{-| What says how a kernel's tokens follow one another: Umgeni.Concrete in Elm, or streams.mooi.
-}
type By
    = ByTheInterpreter
    | ByTheEquations


type alias Lowering =
    { process : String
    , options : Umgeni.Gpu.Lower.Options
    }


type Answer
    = Called (List (Result Error (Value Int)))
    | Parsed (List Nile.Ast.Module)
    | Elaborated Umgeni.Elaborate.Outcome
    | Ran (List Umgeni.Run.Token)
    | Compiled Umgeni.Compile.Compiled
    | Lowered (List (Result String Umgeni.Gpu.Lower.Plan))
    | Textured (List (Result String String))
    | Interpreted (List (Result String Umgeni.Concrete.Ran))
    | KernelsFound (List Umgeni.Concrete.KernelInfo)


run : Request -> Result String Answer
run asked =
    case asked of
        RunMooi { source, calls } ->
            Mooi.Trial.run source calls
                |> Result.map Called

        Parse nile ->
            Nile.Parse.parseProgram nile
                |> Result.map Parsed

        Elaborate { nile, equations } ->
            Nile.Parse.parseProgram nile
                |> Result.andThen (Umgeni.Elaborate.elaborate equations)
                |> Result.map Elaborated

        Run { nile, equations } { process, params, input } ->
            Nile.Parse.parseProgram nile
                |> Result.andThen (Umgeni.Elaborate.elaborate equations)
                |> Result.andThen (\outcome -> Umgeni.Run.run outcome.ir process params input)
                |> Result.map Ran

        Compile { nile, equations } how ->
            Umgeni.Compile.compile how equations nile
                |> Result.map Compiled

        Lower { nile, equations } how wanted ->
            Umgeni.Compile.library how equations nile
                |> Result.map (\library -> Lowered (List.map (lower library) wanted))

        Textures { nile, equations } how wanted ->
            Umgeni.Compile.library how equations nile
                |> Result.map (\library -> Textured (List.map (Umgeni.Gpu.Texture.texture library.ir) wanted))

        Interpret { nile, equations } how wanted ->
            Nile.Parse.parseProgram nile
                |> Result.andThen (Umgeni.Concrete.load (numbers how.directions) equations)
                |> Result.map (\library -> Interpreted (List.map (interpret library how.streams) wanted))

        Kernels { nile, equations } wanted ->
            Nile.Parse.parseProgram nile
                |> Result.andThen (Umgeni.Concrete.kernels equations wanted)
                |> Result.map KernelsFound


numbers : Int -> Umgeni.Concrete.Numbers s
numbers directions =
    if directions > 0 then
        Umgeni.Dual.Numbers.duals directions

    else
        Umgeni.Concrete.reals


interpret : Umgeni.Concrete.Library -> Maybe String -> Interpreting -> Result String Umgeni.Concrete.Ran
interpret library streams wanted =
    case ( wanted.by, streams ) of
        ( ByTheInterpreter, _ ) ->
            Umgeni.Concrete.run library wanted.process wanted.params wanted.input

        ( ByTheEquations, Just streamEquations ) ->
            Umgeni.Concrete.byStreams streamEquations library wanted.process wanted.params wanted.input
                |> Result.map (\output -> { output = output, mostWaiting = 0 })

        ( ByTheEquations, Nothing ) ->
            Err "a run by streams.mooi needs its text: send it as mooi.streams"


lower : Umgeni.Compile.Library -> Lowering -> Result String Umgeni.Gpu.Lower.Plan
lower library wanted =
    Umgeni.Gpu.Lower.lower wanted.options library.ir wanted.process


request : D.Decoder Request
request =
    D.field "task" D.string
        |> D.andThen
            (\task ->
                case task of
                    "mooi" ->
                        D.map2 (\source calls -> RunMooi { source = source, calls = calls })
                            (D.field "source" D.string)
                            (D.field "calls" (D.list call))

                    "parse" ->
                        D.map Parse sources

                    "elaborate" ->
                        D.map Elaborate texts

                    "run" ->
                        D.map2 Run texts running

                    "compile" ->
                        D.map2 Compile texts options

                    "lower" ->
                        D.map3 Lower texts options (D.field "pipelines" (D.list lowering))

                    "textures" ->
                        D.map3 Textures texts options (D.field "processes" (D.list D.string))

                    "interpret" ->
                        D.map3 Interpret texts reading (D.field "runs" (D.list interpreting))

                    "kernels" ->
                        D.map2 Kernels texts whichKernels

                    _ ->
                        D.fail ("no task '" ++ task ++ "'")
            )


texts : D.Decoder Texts
texts =
    D.map2 Texts
        sources
        (D.field "mooi"
            (D.map5 Umgeni.Elaborate.Sources
                (D.field "syntax" D.string)
                (D.field "values" D.string)
                (D.field "nile" D.string)
                (D.field "sugar" D.string)
                (D.field "pipelines" D.string)
            )
        )


running : D.Decoder Running
running =
    D.map3 Running
        (D.field "process" D.string)
        (D.field "params" (D.list D.float))
        (D.field "input" (D.list (D.list D.float)))


whichKernels : D.Decoder Umgeni.Elaborate.Wanted
whichKernels =
    D.oneOf [ D.field "all" D.bool, D.succeed False ]
        |> D.map
            (\all ->
                if all then
                    Umgeni.Elaborate.EveryKernel

                else
                    Umgeni.Elaborate.PlainKernels
            )


reading : D.Decoder Reading
reading =
    D.map2 Reading
        (D.oneOf [ D.field "directions" D.int, D.succeed 0 ])
        (D.maybe (D.at [ "mooi", "streams" ] D.string))


interpreting : D.Decoder Interpreting
interpreting =
    let
        token =
            D.list D.float
    in
    D.map4 Interpreting
        (D.field "process" D.string)
        (D.oneOf [ D.field "params" token, D.succeed [] ])
        (D.field "input" (D.list token))
        (D.oneOf [ D.field "by" (D.andThen byNamed D.string), D.succeed ByTheInterpreter ])


byNamed : String -> D.Decoder By
byNamed name =
    if name == "streams" then
        D.succeed ByTheEquations

    else
        D.fail ("nothing runs a kernel by '" ++ name ++ "'")


lowering : D.Decoder Lowering
lowering =
    D.map2 Lowering
        (D.field "process" D.string)
        (D.map3 Umgeni.Gpu.Lower.Options
            (D.field "extent" (D.list D.int))
            (D.field "sink" sink)
            (D.oneOf [ D.field "stackCap" D.int, D.succeed Umgeni.Gpu.Lower.defaultStackCap ])
        )


sink : D.Decoder Umgeni.Gpu.Sink.Sink
sink =
    D.oneOf
        [ D.andThen sinkNamed D.string
        , D.map Umgeni.Gpu.Sink.appended (D.field "appended" D.int)
        ]


sinkNamed : String -> D.Decoder Umgeni.Gpu.Sink.Sink
sinkNamed name =
    case name of
        "coverage" ->
            D.succeed Umgeni.Gpu.Sink.coverage

        "spans" ->
            D.succeed Umgeni.Gpu.Sink.spans

        _ ->
            D.fail ("no sink '" ++ name ++ "'")


options : D.Decoder Umgeni.Compile.Options
options =
    let
        or default name decoder =
            D.oneOf [ D.at [ "options", name ] decoder, D.succeed default ]

        to =
            Umgeni.Compile.defaults
    in
    D.map7 Umgeni.Compile.Options
        (or to.target "target" (D.andThen targetNamed D.string))
        (or to.directions "directions" D.int)
        (or to.fuse "fuse" D.bool)
        (or to.share "cse" D.bool)
        (or to.tail "tail" D.bool)
        (or to.boolCond "boolCond" D.bool)
        (or to.countOps "countOps" D.bool)


targetNamed : String -> D.Decoder Target
targetNamed name =
    case name of
        "js" ->
            D.succeed JavaScript

        "wasm" ->
            D.succeed WebAssembly

        _ ->
            D.fail ("no target '" ++ name ++ "'")


sources : D.Decoder (List String)
sources =
    D.field "sources" (D.list D.string)


call : D.Decoder Mooi.Trial.Call
call =
    D.map2 Mooi.Trial.Call (D.index 0 D.string) (D.index 1 (D.list Mooi.Json.decoder))


encode : Answer -> E.Value
encode said =
    case said of
        Called calls ->
            E.list cameTo calls

        Parsed modules ->
            E.list syntaxTree modules

        Elaborated { ir, unsupported, templates } ->
            E.object
                [ ( "ir", Umgeni.Ir.Wire.module_ ir )
                , ( "unsupported", E.list refusal unsupported )
                , ( "templates", E.list E.string templates )
                ]

        Ran tokens ->
            E.list (E.list E.float) tokens

        Compiled { source, ir, unsupported, templates, modules } ->
            E.object
                [ ( "source", E.string source )
                , ( "ir", Umgeni.Ir.Wire.module_ ir )
                , ( "unsupported", E.list refusal unsupported )
                , ( "templates", E.list E.string templates )
                , ( "modules", E.list syntaxTree modules )
                ]

        Lowered plans ->
            E.list (orRefused (\made -> [ ( "plan", Umgeni.Gpu.Wire.plan made ) ])) plans

        Textured textures ->
            E.list texture textures

        Interpreted runs ->
            E.list interpreted runs

        KernelsFound kernels ->
            E.list kernelFound kernels


syntaxTree : Nile.Ast.Module -> E.Value
syntaxTree tree =
    Mooi.Json.encode (Nile.Encode.module_ tree)


kernelFound : Umgeni.Concrete.KernelInfo -> E.Value
kernelFound kernel =
    E.object
        [ ( "name", E.string kernel.name )
        , ( "paramWidth", E.int kernel.paramWidth )
        , ( "inputWidth", E.int kernel.inputWidth )
        , ( "outputWidth", E.int kernel.outputWidth )
        ]


interpreted : Result String Umgeni.Concrete.Ran -> E.Value
interpreted outcome =
    case outcome of
        Ok ran ->
            E.object [ ( "output", E.list (E.list E.float) ran.output ), ( "waiting", E.int ran.mostWaiting ) ]

        Err why ->
            E.object [ ( "error", E.string why ) ]


orRefused : (a -> List ( String, E.Value )) -> Result String a -> E.Value
orRefused fields outcome =
    case outcome of
        Ok made ->
            E.object (fields made)

        Err reason ->
            E.object [ ( "refused", E.string reason ) ]


texture : Result String String -> E.Value
texture outcome =
    case outcome of
        Ok wgsl ->
            E.object [ ( "ok", E.bool True ), ( "wgsl", E.string wgsl ) ]

        Err reason ->
            E.object [ ( "ok", E.bool False ), ( "reason", E.string reason ) ]


refusal : { name : String, reason : String } -> E.Value
refusal { name, reason } =
    E.object [ ( "name", E.string name ), ( "reason", E.string reason ) ]


cameTo : Result Error (Value Int) -> E.Value
cameTo outcome =
    case outcome of
        Ok value ->
            E.object [ ( "value", Mooi.Json.encode value ) ]

        Err (Refused why) ->
            E.object [ ( "refused", E.string why ) ]

        Err (Broken why) ->
            E.object [ ( "broken", E.string why ) ]


result : Result String E.Value -> E.Value
result outcome =
    case outcome of
        Ok answered ->
            E.object [ ( "ok", answered ) ]

        Err why ->
            E.object [ ( "error", E.string why ) ]

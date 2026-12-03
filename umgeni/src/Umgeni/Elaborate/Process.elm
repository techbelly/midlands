module Umgeni.Elaborate.Process exposing (Desugared, Loaded, desugar, family, kernel, pipeline, refused)

{-| Each kind of process, elaborated: a kernel, a family, a pipeline.

The equations do the work. A kernel's sugar is written out by sugar.mooi
and its statements are staged by nile.mooi (Umgeni.Staged); a pipeline's
stages are worked out by pipelines.mooi; a family is its members staged one
by one and handed to Umgeni.Substitute. What is here is asking them, with
what the program declares, and reading what they answer.

-}

import Dict
import Mooi exposing (Error(..), Value(..))
import Nile.Ast as A
import Nile.Encode
import Set exposing (Set)
import Umgeni.Data as Data
import Umgeni.Elaborate.Declared as Declared exposing (Declared)
import Umgeni.Elaborate.Host as Host
import Umgeni.Ir as Ir
import Umgeni.Ir.Read as Read
import Umgeni.Meaning as Meaning
import Umgeni.Results as Results
import Umgeni.Shape as Shape exposing (ParamGroup, Stream)
import Umgeni.Staged as Staged exposing (Semantics, Staging, V)
import Umgeni.Substitute as Substitute


{-| A program's declarations, and the equations loaded for it.
-}
type alias Loaded =
    { declared : Declared
    , semantics : Semantics
    , sugar : Mooi.Program Staging
    , pipelines : Mooi.Program Staging
    }


{-| A complaint about the program, not about the compiler: the process is
left out, with the reason, and the rest of the library compiles.
-}
refused : Result String a -> Result Error a
refused =
    Result.mapError Refused


ask : Mooi.Program Staging -> String -> List V -> Result Error V
ask equations name arguments =
    Staged.run (Meaning.call equations name arguments)



-- SUGAR


{-| A process with its sugar written out: the kernel as the equations of
nile.mooi take it (syntax, which only they look into), and what the sugar
declared, kept for a back end that would lower it another way.
-}
type alias Desugared =
    { kernel : V
    , sugar : Sugar
    }


{-| A scan is a running reduction within runs of one key; a window is each
token with the one after it, perhaps within segments of one key. Keys are
fields of the input, by name.
-}
type Sugar
    = NoSugar
    | Scan { key : String, operator : String, identity : Float }
    | Window (Maybe String)


{-| sugar.mooi is asked to rewrite a scan as the state it keeps, a window
as the token it remembers.
-}
desugar : Mooi.Program Staging -> Declared -> A.Process -> Result Error Desugared
desugar sugar declared process =
    ask sugar "desugar" [ Nile.Encode.process process, Host.fieldNames declared ]
        |> Result.andThen
            (\answer ->
                Result.map (Desugared (Data.field "kernel" answer)) (sugarDeclared (Data.field "declared" answer))
            )


sugarDeclared : V -> Result Error Sugar
sugarDeclared declared =
    case ( Data.field "scan" declared, Data.field "window" declared ) of
        ( (Rec _) as scan, _ ) ->
            case ( Data.field "op" scan, Data.field "identity" scan ) of
                ( Str operator, Num identity ) ->
                    Ok (Scan { key = Data.text (Data.field "key" scan), operator = operator, identity = identity })

                _ ->
                    Err (Broken "a scan was declared without its operator")

        ( _, (Rec _) as window ) ->
            case Data.field "key" window of
                Str key ->
                    Ok (Window (Just key))

                _ ->
                    Ok (Window Nothing)

        _ ->
            Ok NoSugar


{-| What the sugar declared, with each key as its offset in the token.
-}
access : Stream -> Sugar -> Result Error (Maybe Ir.Access)
access stream sugar =
    let
        offsetOf key what =
            refused (Shape.realField stream.input key what)
    in
    case sugar of
        NoSugar ->
            Ok Nothing

        Scan scan ->
            offsetOf scan.key "scan key"
                |> Result.map (\offset -> Just (Ir.Scan { key = offset, operator = scan.operator, identity = scan.identity }))

        Window Nothing ->
            Ok (Just (Ir.Window Nothing))

        Window (Just key) ->
            offsetOf key "window segment key"
                |> Result.map (\offset -> Just (Ir.Window (Just offset)))



-- A KERNEL


{-| A kernel, staged: with ⇒ statements still in it if it has any.
-}
kernel : Loaded -> A.Process -> Stream -> Result Error Ir.Kernel
kernel loaded process stream =
    desugar loaded.sugar loaded.declared process
        |> Result.andThen (toStage loaded.declared process stream)
        |> Result.andThen (Staged.stageKernel loaded.semantics)


toStage : Declared -> A.Process -> Stream -> Desugared -> Result Error { kernel : V, name : String, params : List ParamGroup, stream : Stream, access : Maybe Ir.Access }
toStage declared process stream desugared =
    Result.map2
        (\declaredAccess params -> { kernel = desugared.kernel, name = process.name, params = params, stream = stream, access = declaredAccess })
        (access stream desugared.sugar)
        (refused (Declared.paramGroups declared process))



-- A FAMILY


{-| A process with a `⇒` part way through, with everything it can
substitute into, however many steps away: the stream processes it may
become (its members) and the generators it may call.
-}
family : Loaded -> A.Process -> Result Error (List Ir.Process)
family loaded root =
    refused (Declared.plainStream loaded.declared root.name root.type_)
        |> Result.andThen
            (\stream ->
                Result.map2
                    (\reached params ->
                        { root = root.name
                        , paramWidth = Shape.paramWidth params
                        , inputWidth = Shape.width stream.input
                        , outputWidth = Shape.width stream.output
                        , members = reached.members
                        , generators = reached.generators
                        }
                    )
                    (reach loaded { name = root.name, stream = stream } root.name nothingReached)
                    (refused (Declared.paramGroups loaded.declared root))
            )
        |> Result.andThen Substitute.assembleFamily


type alias Root =
    { name : String
    , stream : Stream
    }


type alias Reached =
    { seen : Set String
    , members : List Ir.Kernel
    , generators : List Substitute.Generator
    }


nothingReached : Reached
nothingReached =
    { seen = Set.empty, members = [], generators = [] }


{-| A process by name, and then all it substitutes into, each once.
-}
reach : Loaded -> Root -> String -> Reached -> Result Error Reached
reach loaded root name reached =
    if Set.member name reached.seen then
        Ok reached

    else
        case Dict.get name loaded.declared.processes of
            Nothing ->
                Err (Broken ("a mid-stream ⇒ names '" ++ name ++ "', which is no process"))

            Just process ->
                streamStandingIn loaded.declared root process
                    |> Result.andThen (\stream -> visitMember loaded process stream { reached | seen = Set.insert name reached.seen })
                    |> Result.andThen (\visited -> Results.fold (reach loaded root) visited (Declared.forwardTargets (Declared.processStmts process)))


{-| A process can stand in for the root if its tokens are as wide as the
root's, in and out.
-}
streamStandingIn : Declared -> Root -> A.Process -> Result Error Stream
streamStandingIn declared root process =
    let
        widths stream =
            ( Shape.width stream.input, Shape.width stream.output )

        fits stream =
            widths stream == widths root.stream
    in
    refused (Declared.streamOf declared process.type_)
        |> Result.andThen
            (\stream ->
                case stream of
                    Just plain ->
                        if fits plain then
                            Ok plain

                        else
                            Err (differs root process)

                    Nothing ->
                        Err (differs root process)
            )


differs : Root -> A.Process -> Error
differs root process =
    Refused ("'" ++ process.name ++ "' cannot stand in for '" ++ root.name ++ "': stream types differ")


visitMember : Loaded -> A.Process -> Stream -> Reached -> Result Error Reached
visitMember loaded process stream reached =
    if Set.member process.name loaded.declared.generators then
        generator loaded process
            |> Result.map (\made -> { reached | generators = reached.generators ++ [ made ] })

    else
        kernel loaded process stream
            |> Result.map (\made -> { reached | members = reached.members ++ [ made ] })


{-| A generator's body for the frame interpreter: its parameters live in the
frame, and its prologue's declarations are plain locals.
-}
generator : Loaded -> A.Process -> Result Error Substitute.Generator
generator loaded process =
    Result.map2
        (\params stream -> { prologue = List (List.map Nile.Encode.stmt process.prologue), name = process.name, params = params, stream = stream })
        (refused (Declared.paramGroups loaded.declared process))
        (refused (Declared.plainStream loaded.declared process.name process.type_))
        |> Result.andThen (Staged.stageGenerator loaded.semantics)



-- A PIPELINE


{-| pipelines.mooi is asked what the stages are, given the pipeline as
written, its parameters over their slots, no processes handed to it, and
what comes in.
-}
pipeline : Loaded -> A.Process -> List A.PipelineElem -> Result Error Ir.Pipeline
pipeline loaded process elements =
    Result.map2 Tuple.pair
        (refused (Declared.plainStream loaded.declared process.name process.type_))
        (refused (Declared.paramGroups loaded.declared process))
        |> Result.andThen
            (\( stream, groups ) ->
                ask loaded.pipelines "pipeline" [ Str process.name, List (List.map Nile.Encode.pipelineElem elements), overSlots groups, Meaning.noNames, Shape.encode stream.input ]
                    |> Result.andThen (\answer -> Result.mapError Broken (Read.stages (Data.field "stages" answer)))
                    |> Result.map (\stages -> { name = process.name, paramWidth = Shape.paramWidth groups, stages = stages })
            )


{-| A pipeline's parameters by name, each reading its own slots.
-}
overSlots : List ParamGroup -> V
overSlots groups =
    Data.record (Shape.paramEnv groups (\shape at -> Shape.fromSlots shape "param" at))

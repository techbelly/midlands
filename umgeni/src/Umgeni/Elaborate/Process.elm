module Umgeni.Elaborate.Process exposing
    ( Desugared
    , Loaded
    , desugar
    , family
    , kernel
    , load
    , loadSugar
    , pipeline
    )

{-| Each kind of process, elaborated: a kernel, a family, a pipeline.

The equations do the work. A kernel's sugar is written out by sugar.mooi
and its statements are staged by nile.mooi (Umgeni.Staged); a pipeline's
stages are worked out by pipelines.mooi; a family is its members staged one
by one and handed to Umgeni.Substitute. What is here is loading them,
asking them, with what the program declares, and reading what they answer.

-}

import Dict
import Mooi exposing (Error(..), Value(..))
import Mooi.Data as Data
import Mooi.Prelude
import Nile.Ast as A
import Nile.Encode
import Set exposing (Set)
import Umgeni.Elaborate.Declared as Declared exposing (Declared, refused)
import Umgeni.Elaborate.Host as Host
import Umgeni.Ir as Ir
import Umgeni.Ir.Read as Read
import Umgeni.Meaning as Meaning
import Umgeni.Results as Results
import Umgeni.Shape as Shape exposing (ParamGroup, Stream)
import Umgeni.Staged as Staged exposing (Semantics, Staging, Unstaged, V)
import Umgeni.Substitute as Substitute



-- THE EQUATIONS


{-| A program's declarations, and the equations loaded for it.
-}
type alias Loaded =
    { declared : Declared
    , semantics : Semantics
    , sugar : Mooi.Program Staging
    , pipelines : Mooi.Program Staging
    }


{-| Each file of equations, given what it may ask of the program.
pipelines.mooi works on values, so it has values.mooi with it, and like
nile.mooi it writes Nile as syntax.mooi says.
-}
load :
    { syntax : String, values : String, nile : String, sugar : String, pipelines : String }
    -> Declared
    -> Result String Loaded
load sources declared =
    Staged.load { syntax = sources.syntax, values = sources.values, nile = sources.nile } (Host.programInfo declared)
        |> Result.andThen
            (\semantics ->
                Result.map2
                    (\sugar pipelines -> { declared = declared, semantics = semantics, sugar = sugar, pipelines = pipelines })
                    (loadSugar sources)
                    (Mooi.load (String.join "\n" [ sources.syntax, sources.values, sources.pipelines ]) (Host.forPipelines declared semantics))
            )


{-| sugar.mooi builds plain Nile, and writes it as syntax.mooi says.
-}
loadSugar : { sources | syntax : String, sugar : String } -> Result String (Mooi.Program Staging)
loadSugar sources =
    Mooi.load (sources.syntax ++ "\n" ++ sources.sugar) Mooi.Prelude.prelude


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


{-| A scan is a running reduction within runs of one key, which may be
several fields together; a window is each token with the one after it,
perhaps within segments of one key. Keys are fields of the input, by name.
-}
type Sugar
    = NoSugar
    | Scan { keys : List String, operator : String, identity : Float }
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
            scanDeclared scan

        ( _, (Rec _) as window ) ->
            Ok (Window (Data.string (Data.field "key" window)))

        _ ->
            Ok NoSugar


scanDeclared : V -> Result Error Sugar
scanDeclared scan =
    case ( Data.field "op" scan, Data.field "identity" scan, Data.listOf Data.string (Data.field "keys" scan) ) of
        ( Str operator, Num identity, Just keys ) ->
            Ok (Scan { keys = keys, operator = operator, identity = identity })

        _ ->
            Err (Broken "a scan was declared without its operator")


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
            Results.traverse (\key -> offsetOf key "scan key") scan.keys
                |> Result.map
                    (\offsets -> Just (Ir.Scan { keys = offsets, operator = scan.operator, identity = scan.identity }))

        Window Nothing ->
            Ok (Just (Ir.Window Nothing))

        Window (Just key) ->
            offsetOf key "window segment key"
                |> Result.map (\offset -> Just (Ir.Window (Just offset)))



-- A KERNEL


{-| A kernel, staged: with ⇒ statements still in it if it has any.
-}
kernel : Loaded -> A.Process -> Result Error Ir.Kernel
kernel loaded process =
    refused (Declared.plainStream loaded.declared process.name process.type_)
        |> Result.andThen (kernelOver loaded process)


{-| A kernel staged over stream types that need not be the ones it was
written with: a family's member is staged over the ones it stands in with.
-}
kernelOver : Loaded -> A.Process -> Stream -> Result Error Ir.Kernel
kernelOver loaded process stream =
    desugar loaded.sugar loaded.declared process
        |> Result.andThen (unstaged loaded.declared process stream)
        |> Result.andThen (Staged.stageKernel loaded.semantics)


unstaged : Declared -> A.Process -> Stream -> Desugared -> Result Error Unstaged
unstaged declared process stream desugared =
    Result.map2
        (\declaredAccess params ->
            { kernel = desugared.kernel
            , name = process.name
            , params = params
            , stream = stream
            , access = declaredAccess
            }
        )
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
        |> Result.andThen (familyOver loaded root)
        |> Result.andThen Substitute.assembleFamily


familyOver : Loaded -> A.Process -> Stream -> Result Error Substitute.Family
familyOver loaded root stream =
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
                let
                    targets =
                        Declared.forwardTargets (Declared.processStatements process)

                    seen =
                        { reached | seen = Set.insert name reached.seen }
                in
                streamStandingIn loaded.declared root process
                    |> Result.andThen (\stream -> visit loaded process stream seen)
                    |> Result.andThen (\visited -> Results.fold (reach loaded root) visited targets)


{-| A process can stand in for the root if its tokens are as wide as the
root's, in and out.
-}
streamStandingIn : Declared -> Root -> A.Process -> Result Error Stream
streamStandingIn declared root process =
    let
        fits stream =
            (Shape.width stream.input == Shape.width root.stream.input)
                && (Shape.width stream.output == Shape.width root.stream.output)

        differs =
            Refused ("'" ++ process.name ++ "' cannot stand in for '" ++ root.name ++ "': stream types differ")
    in
    refused (Declared.streamOf declared process.type_)
        |> Result.andThen
            (\stream ->
                case stream of
                    Just plain ->
                        if fits plain then
                            Ok plain

                        else
                            Err differs

                    Nothing ->
                        Err differs
            )


{-| A process reached is a generator to be called or a member to become.
-}
visit : Loaded -> A.Process -> Stream -> Reached -> Result Error Reached
visit loaded process stream reached =
    if Set.member process.name loaded.declared.generators then
        generator loaded process
            |> Result.map (\made -> { reached | generators = reached.generators ++ [ made ] })

    else
        kernelOver loaded process stream
            |> Result.map (\made -> { reached | members = reached.members ++ [ made ] })


{-| A generator's body for the frame interpreter: its parameters live in the
frame, and its prologue's declarations are plain locals.
-}
generator : Loaded -> A.Process -> Result Error Substitute.Generator
generator loaded process =
    Result.map2
        (\params stream ->
            { prologue = List (List.map Nile.Encode.statement process.prologue)
            , name = process.name
            , params = params
            , stream = stream
            }
        )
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
    refused (Declared.plainStream loaded.declared process.name process.type_)
        |> Result.andThen
            (\stream ->
                refused (Declared.paramGroups loaded.declared process)
                    |> Result.andThen (stagesOf loaded process elements stream)
            )


stagesOf : Loaded -> A.Process -> List A.PipelineElem -> Stream -> List ParamGroup -> Result Error Ir.Pipeline
stagesOf loaded process elements stream groups =
    let
        asWritten =
            List (List.map Nile.Encode.pipelineElem elements)

        comingIn =
            Shape.encode stream.input
    in
    ask loaded.pipelines "pipeline" [ Str process.name, asWritten, overSlots groups, Meaning.noNames, comingIn ]
        |> Result.andThen (\answer -> Result.mapError Broken (Read.stages (Data.field "stages" answer)))
        |> Result.map (\stages -> { name = process.name, paramWidth = Shape.paramWidth groups, stages = stages })


{-| A pipeline's parameters by name, each reading its own slots.
-}
overSlots : List ParamGroup -> V
overSlots groups =
    Data.record (Shape.paramEnv groups (\shape at -> Shape.fromSlots shape "param" at))

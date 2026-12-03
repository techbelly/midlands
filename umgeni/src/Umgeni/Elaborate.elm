module Umgeni.Elaborate exposing
    ( Context
    , Outcome
    , Sources
    , Wanted(..)
    , contexts
    , elaborate
    )

{-| Elaboration: a whole program, from its syntax trees to IR.

Very little of what Nile means is here. It is in the equations, which are
handed the program, one file for each question:

  - sugar.mooi is asked to rewrite a scan or a window into plain Nile;
  - nile.mooi, with values.mooi, is asked what a kernel's statements do,
    read with symbols, which leaves the kernel's IR (Umgeni.Staged);
  - pipelines.mooi is asked what a pipeline's stages are, and in answering
    it asks back about the program: a type, a process's stream, a
    template's body.

What is done here is the bookkeeping around them, in three modules beside
this one. Umgeni.Elaborate.Declared gathers what the program declares
(types, operators, processes) and says what kind each process is: a kernel,
a pipeline, a template (a process that takes processes, written out where
it is used), or a family (a process with a `⇒` part way through, which
Umgeni.Substitute compiles away). Umgeni.Elaborate.Host is the functions
the equations call to ask about the program. Umgeni.Elaborate.Process
loads the equations and elaborates one process of each kind.

This module puts the library together: every process elaborated in turn,
and with them what a host needs, which is each process's parameters by
name and each type's layout in a token. A process that cannot be handled
is listed as unsupported, with the reason, and the rest of the library
compiles.

-}

import Mooi exposing (Error(..), Value)
import Nile.Ast as A
import Set exposing (Set)
import Umgeni.Elaborate.Declared as Declared exposing (Declared, Kind(..), refused)
import Umgeni.Elaborate.Host as Host
import Umgeni.Elaborate.Process as Process exposing (Loaded)
import Umgeni.Ir as Ir
import Umgeni.Meaning as Meaning
import Umgeni.Results as Results
import Umgeni.Shape as Shape exposing (ParamGroup, Shape(..), Stream)
import Umgeni.Staged exposing (Staging)
import Umgeni.Substitute as Substitute


{-| The equations, as text: Nile's meaning is read from them, not written
again here.
-}
type alias Sources =
    { syntax : String
    , values : String
    , nile : String
    , sugar : String
    , pipelines : String
    }


type alias Outcome =
    { ir : Ir.Module
    , unsupported : List Ir.Refusal -- a process that did not elaborate, and why
    , templates : List String -- processes with process-typed parameters: instantiated where they are used
    }


elaborate : Sources -> List A.Module -> Result String Outcome
elaborate sources modules =
    let
        declarations =
            List.concat modules
    in
    Declared.declare declarations
        |> Result.andThen (Process.load sources)
        |> Result.andThen
            (\loaded ->
                Result.map2 (assemble declarations loaded.declared)
                    (hostProcesses loaded.declared declarations)
                    (compile loaded declarations)
            )



-- EVERY PROCESS IN TURN


type alias Compiling =
    { processes : List Ir.Process
    , unsupported : List Ir.Refusal
    , templates : List String
    }


compile : Loaded -> List A.TopLevel -> Result String Compiling
compile loaded declarations =
    Results.fold (compileProcess loaded)
        { processes = [], unsupported = [], templates = [] }
        (List.filterMap processDefined declarations)


processDefined : A.TopLevel -> Maybe A.Process
processDefined declaration =
    case declaration of
        A.ProcessDef process ->
            Just process

        _ ->
            Nothing


{-| A process the program is at fault for is left out, with the reason;
one the compiler is at fault for stops everything.
-}
compileProcess : Loaded -> A.Process -> Compiling -> Result String Compiling
compileProcess loaded process compiling =
    case make loaded process of
        Ok WrittenOutWhereUsed ->
            Ok { compiling | templates = compiling.templates ++ [ process.name ] }

        Ok (Compiled processes) ->
            Ok { compiling | processes = compiling.processes ++ processes }

        Err (Refused reason) ->
            Ok { compiling | unsupported = compiling.unsupported ++ [ { name = process.name, reason = reason } ] }

        Err (Broken reason) ->
            Err ("'" ++ process.name ++ "': " ++ reason)


{-| What a definition comes to. A template comes to nothing of its own.
-}
type Made
    = Compiled (List Ir.Process)
    | WrittenOutWhereUsed


make : Loaded -> A.Process -> Result Error Made
make loaded process =
    case Declared.kindOf loaded.declared process of
        Template ->
            Ok WrittenOutWhereUsed

        Family ->
            Result.map Compiled (Process.family loaded process)

        PipelineDefinition body ->
            Process.pipeline loaded process body
                |> Result.map (\pipeline -> Compiled [ Ir.PipelineProcess pipeline ])

        Kernel ->
            Process.kernel loaded process
                |> Result.andThen Substitute.plainKernel
                |> Result.map (\kernel -> Compiled [ Ir.KernelProcess kernel ])



-- THE LIBRARY, PUT TOGETHER


assemble : List A.TopLevel -> Declared -> List HostProcess -> Compiling -> Outcome
assemble declarations declared hosts compiling =
    let
        standing =
            dropBroken (List.filterMap pipelineCompiled compiling.processes)
                { compiled =
                    Set.fromList
                        (List.map Ir.processName compiling.processes ++ List.map (\supplied -> supplied.host.name) hosts)
                , unsupported = compiling.unsupported
                }

        compiled name =
            Set.member name standing.compiled

        processesStanding =
            List.filter (\process -> compiled process.name) (Declared.processesInOrder declarations declared)
    in
    { ir =
        { processes = List.filter (\process -> compiled (Ir.processName process)) compiling.processes
        , host = List.map .host hosts
        , signatures =
            List.map (\supplied -> signature supplied.host.name supplied.params) hosts
                ++ List.filterMap (signatureOf declared) processesStanding
        , types = List.filterMap recordLayout (Declared.typesInOrder declarations declared)
        }
    , unsupported = standing.unsupported
    , templates = compiling.templates
    }


{-| A process type with parameters is a process the host supplies: its
signature is all Nile knows.
-}
type alias HostProcess =
    { host : Ir.Host
    , params : List ParamGroup
    }


hostProcesses : Declared -> List A.TopLevel -> Result String (List HostProcess)
hostProcesses declared declarations =
    Results.traverse (hostProcess declared) (List.filterMap suppliedByHost declarations)


suppliedByHost : A.TopLevel -> Maybe { name : String, params : List A.Param, type_ : A.ProcessType }
suppliedByHost declaration =
    case declaration of
        A.ProcessTypeDef name (Just params) type_ ->
            Just { name = name, params = params, type_ = type_ }

        _ ->
            Nothing


hostProcess : Declared -> { name : String, params : List A.Param, type_ : A.ProcessType } -> Result String HostProcess
hostProcess declared supplied =
    Result.map2
        (\stream groups ->
            { host =
                { name = supplied.name
                , paramWidth = Shape.paramWidth groups
                , inputWidth = Shape.width stream.input
                , outputWidth = Shape.width stream.output
                }
            , params = groups
            }
        )
        (Declared.plainStream declared supplied.name supplied.type_)
        (Results.traverse (Declared.paramGroup declared) supplied.params)


signatureOf : Declared -> A.Process -> Maybe Ir.Signature
signatureOf declared process =
    Result.toMaybe (Declared.paramGroups declared process)
        |> Maybe.map (signature process.name)


signature : String -> List ParamGroup -> Ir.Signature
signature name groups =
    let
        params group =
            List.map (\param -> { name = param, width = Shape.width group.shape }) group.names
    in
    { name = name, params = List.concatMap params groups }


recordLayout : { name : String, shape : Shape } -> Maybe Ir.RecordLayout
recordLayout { name, shape } =
    case shape of
        Record _ _ ->
            Just { name = name, width = Shape.width shape, fields = Shape.tokenLayout shape }

        Real ->
            Nothing


{-| The names of the processes that stand, and those that fell, each with
the reason.
-}
type alias Standing =
    { compiled : Set String
    , unsupported : List Ir.Refusal
    }


{-| A pipeline is only as good as its stages: one that names a process that
did not compile is unsupported too, and so on outward.
-}
dropBroken : List Ir.Pipeline -> Standing -> Standing
dropBroken pipelines standing =
    let
        after =
            List.foldl dropIfBroken standing pipelines
    in
    if Set.size after.compiled == Set.size standing.compiled then
        standing

    else
        dropBroken pipelines after


dropIfBroken : Ir.Pipeline -> Standing -> Standing
dropIfBroken pipeline standing =
    let
        missing =
            List.filter (\name -> not (Set.member name standing.compiled)) (stageNames pipeline.stages)
    in
    case ( Set.member pipeline.name standing.compiled, missing ) of
        ( True, first :: _ ) ->
            { compiled = Set.remove pipeline.name standing.compiled
            , unsupported =
                standing.unsupported
                    ++ [ { name = pipeline.name, reason = "uses '" ++ first ++ "', which did not compile" } ]
            }

        _ ->
            standing


pipelineCompiled : Ir.Process -> Maybe Ir.Pipeline
pipelineCompiled process =
    case process of
        Ir.PipelineProcess pipeline ->
            Just pipeline

        _ ->
            Nothing


stageNames : List Ir.Stage -> List String
stageNames stages =
    List.concatMap
        (\stage ->
            case stage of
                Ir.Named name _ ->
                    [ name ]

                Ir.DupCat first second ->
                    stageNames first ++ stageNames second

                Ir.DupZip first second ->
                    stageNames first ++ stageNames second

                _ ->
                    []
        )
        stages



-- FOR ANOTHER READING


{-| A kernel as the equations of nile.mooi take it: its syntax with the
sugar written out, its parameters and its stream types. The syntax is plain
data, so a reader with any host can have it (Mooi.plain).
-}
type alias Context =
    { name : String
    , kernel : Value ()
    , params : List ParamGroup
    , stream : Stream
    }


{-| Which processes are wanted as kernels: the ones that take a stream
token by token and nothing more; or every one, which adds the processes
with a ⇒ mid-stream and those that only emit and then pass their input on.
-}
type Wanted
    = PlainKernels
    | EveryKernel


{-| For whoever would read Nile's meaning another way than the compiler
does (Umgeni.Concrete reads it with numbers): what the equations ask of
the program, and the kernels wanted, in the order declared. Pipelines and
templates are not kernels. A kernel beyond what is supported is left out.
-}
contexts : Sources -> Wanted -> List A.Module -> Result String { program : Meaning.ProgramInfo, kernels : List Context }
contexts sources wanted modules =
    let
        declarations =
            List.concat modules
    in
    Declared.declare declarations
        |> Result.andThen
            (\declared ->
                Process.loadSugar sources
                    |> Result.andThen (kernelsWanted wanted declarations declared)
            )


kernelsWanted :
    Wanted
    -> List A.TopLevel
    -> Declared
    -> Mooi.Program Staging
    -> Result String { program : Meaning.ProgramInfo, kernels : List Context }
kernelsWanted wanted declarations declared sugar =
    Declared.processesInOrder declarations declared
        |> List.filter (isWanted wanted declared)
        |> Results.traverse (context sugar declared)
        |> Result.map (\found -> { program = Host.programInfo declared, kernels = List.filterMap identity found })


isWanted : Wanted -> Declared -> A.Process -> Bool
isWanted wanted declared process =
    case ( Declared.kindOf declared process, wanted ) of
        ( Kernel, PlainKernels ) ->
            not (Set.member process.name declared.generators)

        ( Kernel, EveryKernel ) ->
            True

        ( Family, EveryKernel ) ->
            True

        _ ->
            False


context : Mooi.Program Staging -> Declared -> A.Process -> Result String (Maybe Context)
context sugar declared process =
    Result.map3
        (\stream desugared params ->
            { name = process.name
            , kernel = Mooi.plain desugared.kernel
            , params = params
            , stream = stream
            }
        )
        (refused (Declared.plainStream declared process.name process.type_))
        (Process.desugar sugar declared process)
        (refused (Declared.paramGroups declared process))
        |> unlessRefused process.name


{-| What was made of a process, or nothing if the program is at fault and
it is to be left out. A fault of the compiler's stops everything.
-}
unlessRefused : String -> Result Error a -> Result String (Maybe a)
unlessRefused name made =
    case made of
        Ok found ->
            Ok (Just found)

        Err (Refused _) ->
            Ok Nothing

        Err (Broken why) ->
            Err ("'" ++ name ++ "': " ++ why)

module Umgeni.Elaborate exposing (Context, Outcome, Sources, contexts, elaborate)

{-| Elaboration: a whole program, from its syntax trees to IR.

Very little of what Nile means is here. It is in the equations, which this
module hands the program to, one file for each question:

  - sugar.mooi is asked to rewrite a scan or a window into plain Nile
    (`desugar`);
  - nile.mooi, with values.mooi, is asked what a kernel's statements do,
    read with symbols, which leaves the kernel's IR (Umgeni.Staged);
  - pipelines.mooi is asked what a pipeline's stages are (`pipeline`), and
    in answering it asks back about the program: a type, a process's
    stream, a template's body. Those answers are the host functions made
    here.

What this module does itself is the bookkeeping around them. It gathers
what the program declares (types, operators, processes). It decides what
kind each process is: a kernel, a pipeline, a template (a process that
takes processes, written out where it is used), a generator, or a family
(a process with a `⇒` part way through, which Umgeni.Substitute compiles
away). And it puts the module together, with what a host needs: each
process's parameters by name, each type's layout in a token.

A process it cannot handle is listed as unsupported, with the reason, and
the rest of the library compiles.

-}

import Dict exposing (Dict)
import Mooi exposing (Error(..), Value(..), andThen, fn1, fn2, fn3, pure1, pure2, pure3, succeed)
import Mooi.Prelude
import Nile.Ast as A
import Nile.Decode
import Nile.Encode
import Set exposing (Set)
import Umgeni.Ir as Ir
import Umgeni.Ir.Read as Read
import Umgeni.Meaning as Meaning exposing (OpEntry)
import Umgeni.Shape as Shape exposing (ParamGroup, Shape(..), Stream)
import Umgeni.Staged as Staged exposing (Semantics, Staging, V)
import Umgeni.Substitute as Substitute


{-| The equations, as text: Nile's meaning is read from them, not written
again here.
-}
type alias Sources =
    { values : String
    , nile : String
    , sugar : String
    , pipelines : String
    }


type alias Outcome =
    { ir : Ir.Module
    , unsupported : List ( String, String ) -- a process that did not elaborate, and why
    , templates : List String -- processes with process-typed parameters: instantiated where they are used
    }


{-| What a program declares: its types, operators and processes, by name.
-}
type alias Declared =
    { types : Dict String Shape
    , ops : Dict String OpEntry
    , streams : Dict String (Maybe Stream) -- every process and process type; Nothing: not a plain stream
    , processes : Dict String A.Process
    , generators : Set String -- no ∀: emit a finite sequence, then pass input through
    }


type alias Loaded =
    { declared : Declared
    , semantics : Semantics
    , sugar : Mooi.Program Staging
    , pipelines : Mooi.Program Staging
    }



-- TYPES, SIGNATURES, OPERATORS


resolve : Dict String Shape -> Maybe String -> A.Type -> Result String Shape
resolve types name t =
    case t of
        A.NamedType "Real" ->
            Ok Real

        A.NamedType other ->
            Result.fromMaybe ("unknown type '" ++ other ++ "'") (Dict.get other types)

        A.TupleType elements ->
            all (resolve types Nothing) elements |> Result.map (\shapes -> Record name (List.map (Shape.Field Nothing) shapes))

        A.RecordType groups ->
            all (\g -> resolve types Nothing g.type_ |> Result.map (\shape -> List.map (\n -> Shape.Field (Just n) shape) g.names)) groups
                |> Result.map (\fields -> Record name (List.concat fields))


all : (a -> Result e b) -> List a -> Result e (List b)
all f list =
    List.foldr (\x rest -> Result.map2 (::) (f x) rest) (Ok []) list


{-| A process type's stream types, or nothing when it is not a plain stream.
-}
streamOf : Declared -> A.ProcessType -> Result String (Maybe Stream)
streamOf d t =
    case t of
        A.StreamType input output ->
            Result.map2 (\i o -> Just (Stream i o)) (resolve d.types Nothing input) (resolve d.types Nothing output)

        A.NamedProcess name ->
            Ok (Maybe.withDefault Nothing (Dict.get name d.streams))


{-| The stream types a process must have to be elaborated.
-}
plainStream : Declared -> String -> A.ProcessType -> Result String Stream
plainStream d name t =
    streamOf d t |> Result.andThen (Result.fromMaybe ("'" ++ name ++ "' does not have a plain stream type"))


{-| A process type names a process: the parameter that makes a template.
-}
isProcessType : Declared -> A.Type -> Bool
isProcessType d t =
    case t of
        A.NamedType name ->
            Dict.member name d.streams

        _ ->
            False


isTemplate : Declared -> A.Process -> Bool
isTemplate d p =
    List.any (\g -> isProcessType d g.type_) (Maybe.withDefault [] p.params)


{-| A kernel's parameters, by group, with their shapes.
-}
paramGroups : Declared -> A.Process -> Result String (List ParamGroup)
paramGroups d p =
    all
        (\g ->
            case ( isProcessType d g.type_, g.type_ ) of
                ( True, A.NamedType typeName ) ->
                    Err ("'" ++ p.name ++ "' takes a process-typed parameter ('" ++ typeName ++ "'); higher-order processes are not yet supported")

                _ ->
                    resolve d.types Nothing g.type_ |> Result.map (ParamGroup g.names)
        )
        (Maybe.withDefault [] p.params)


opKey : A.OpDef -> String
opKey def =
    case ( def.fixity, def.closeOp ) of
        ( A.Infix, _ ) ->
            def.op

        ( A.Prefix, _ ) ->
            def.op ++ "_"

        ( A.Outfix, close ) ->
            def.op ++ "_" ++ Maybe.withDefault "" close



-- QUESTIONS ABOUT A PROCESS


{-| A body that is just `⇒ pipeline` is a pipeline definition: that pipeline.
-}
pipelineBody : A.Process -> Maybe (List A.PipelineElem)
pipelineBody p =
    case ( p.prologue, p.forAlls, p.flush ) of
        ( [ A.Forward pipeline ], [], [] ) ->
            Just pipeline

        _ ->
            Nothing


processStmts : A.Process -> List A.Stmt
processStmts p =
    p.prologue ++ List.concatMap .body p.forAlls ++ p.flush


{-| Every statement, with those nested in the branches of an if.
-}
allStmts : List A.Stmt -> List A.Stmt
allStmts stmts =
    List.concatMap
        (\s ->
            case s of
                A.If _ t f ->
                    s :: allStmts t ++ allStmts (Maybe.withDefault [] f)

                _ ->
                    [ s ]
        )
        stmts


{-| The processes a statement list substitutes into.
-}
forwardTargets : List A.Stmt -> List String
forwardTargets stmts =
    allStmts stmts
        |> List.concatMap
            (\s ->
                case s of
                    A.Forward pipeline ->
                        pipeline

                    _ ->
                        []
            )
        |> List.filterMap
            (\e ->
                case e of
                    A.StageApp name _ ->
                        Just name

                    A.StageRef name ->
                        Just name

                    _ ->
                        Nothing
            )


hasForward : List A.Stmt -> Bool
hasForward stmts =
    List.any
        (\s ->
            case s of
                A.Forward _ ->
                    True

                _ ->
                    False
        )
        (allStmts stmts)


{-| What a process definition is, from its shape. A template takes a
process-typed parameter and is instantiated where it is used; a pipeline
definition's whole body is `⇒ …`; a family has a ⇒ anywhere else, so it is
compiled with everything it can become; a kernel is the rest.
-}
type Kind
    = Template
    | PipelineDefinition (List A.PipelineElem)
    | Family
    | Kernel


kindOf : Declared -> A.Process -> Kind
kindOf d p =
    if isTemplate d p then
        Template

    else
        case pipelineBody p of
            Just body ->
                PipelineDefinition body

            Nothing ->
                if hasForward (processStmts p) then
                    Family

                else
                    Kernel



-- THE FIRST PASS: what is declared, so that later definitions can name anything


declare : List A.TopLevel -> Result String Declared
declare decls =
    let
        typesOf =
            List.foldl
                (\decl so ->
                    case decl of
                        A.TypeDef name t ->
                            so |> Result.andThen (\types -> resolve types (Just name) t |> Result.map (\shape -> Dict.insert name shape types))

                        _ ->
                            so
                )
                (Ok Dict.empty)
                decls

        rest types =
            List.foldl
                (\decl so ->
                    so
                        |> Result.andThen
                            (\d ->
                                case decl of
                                    A.TypeDef _ _ ->
                                        Ok d

                                    A.Operator def ->
                                        Result.map2
                                            (\params result -> { d | ops = Dict.insert (opKey def) { params = params, result = result, body = def.body } d.ops })
                                            (all (\( name, t ) -> resolve d.types Nothing t |> Result.map (Tuple.pair name)) def.params)
                                            (resolve d.types Nothing def.resultType)

                                    A.ProcessTypeDef name _ t ->
                                        streamOf d t |> Result.map (\stream -> { d | streams = Dict.insert name stream d.streams })

                                    A.ProcessDef p ->
                                        streamOf d p.type_ |> Result.map (\stream -> { d | streams = Dict.insert p.name stream d.streams, processes = Dict.insert p.name p d.processes })
                            )
                )
                (Ok { types = types, ops = Dict.empty, streams = Dict.empty, processes = Dict.empty, generators = Set.empty })
                decls
    in
    typesOf |> Result.andThen rest |> Result.map classifyGenerators


{-| Generators: no ∀ and no flush body, substituting only into generators.
The greatest such set, so that generators that call one another qualify.
-}
classifyGenerators : Declared -> Declared
classifyGenerators d =
    let
        candidates =
            Dict.filter (\_ p -> List.isEmpty p.forAlls && List.isEmpty p.flush) d.processes |> Dict.keys |> Set.fromList

        shrink set =
            let
                kept =
                    Set.filter
                        (\name ->
                            case Dict.get name d.processes of
                                Just p ->
                                    List.all (\t -> Set.member t set) (forwardTargets (processStmts p))

                                Nothing ->
                                    False
                        )
                        set
            in
            if Set.size kept == Set.size set then
                set

            else
                shrink kept
    in
    { d | generators = shrink candidates }



-- WHAT THE EQUATIONS ASK OF THE PROGRAM


typeOf : Declared -> V -> Result String Shape
typeOf d v =
    Result.fromMaybe "the semantics asked about something that is not a type" (Nile.Decode.type_ v)
        |> Result.andThen (resolve d.types Nothing)


programInfo : Declared -> Meaning.ProgramInfo
programInfo d =
    { resolve = resolve d.types Nothing
    , ops = d.ops
    , params = \name -> Dict.get name d.processes |> Maybe.map (\p -> paramGroups d p |> Result.map (List.concatMap (\g -> List.map (always g.shape) g.names)))
    }


text : V -> String
text v =
    case v of
        Str s ->
            s

        _ ->
            Mooi.toStr v


record : List ( String, V ) -> V
record fields =
    Rec (Dict.fromList fields)


shapeOf : V -> Mooi.M Staging Shape
shapeOf v =
    case Shape.decode v of
        Just shape ->
            succeed shape

        Nothing ->
            Mooi.broken "the semantics gave something that is not a shape"


lifted : Result Error V -> Mooi.M Staging V
lifted r =
    case r of
        Ok v ->
            succeed v

        Err (Refused msg) ->
            Mooi.refuse msg

        Err (Broken msg) ->
            \_ -> Err (Broken msg)


{-| What pipelines.mooi asks: fields of shapes, an argument staged, types,
a process's stream types, templates. A template's process argument is
always written out where the pipeline is built, so it is a closure (the
argument's pipeline and the caller's scope) and a use of the parameter
splices that pipeline in. No process is a value at run time.
-}
pipelineHost : Declared -> Semantics -> Dict String V
pipelineHost d semantics =
    let
        program =
            record
                [ ( "field"
                  , fn2
                        (\shape name ->
                            shapeOf shape
                                |> andThen
                                    (\s -> Meaning.hostFunction (Shape.fieldInfo s (text name) |> Result.map (\( offset, found ) -> record [ ( "offset", Num (toFloat offset) ), ( "shape", Shape.encode found ) ])))
                        )
                  )
                , ( "realField"
                  , fn3 (\shape name what -> shapeOf shape |> andThen (\s -> Meaning.hostFunction (Shape.realField s (text name) (text what) |> Result.map (\offset -> Num (toFloat offset)))))
                  )
                , ( "expr", fn2 (\e env -> lifted (Staged.stageExpr semantics e env)) )
                , ( "type", fn1 (\t -> Meaning.hostFunction (Result.map Shape.encode (typeOf d t))) )
                , ( "stream"
                  , pure1
                        (\name ->
                            case Dict.get (text name) d.streams of
                                Just (Just stream) ->
                                    record [ ( "input", Shape.encode stream.input ), ( "output", Shape.encode stream.output ) ]

                                _ ->
                                    Null
                        )
                  )
                , ( "known", pure1 (\name -> Bool (Dict.member (text name) d.streams)) )
                , ( "template"
                  , pure1
                        (\name ->
                            case Dict.get (text name) d.processes of
                                Just p ->
                                    if isTemplate d p then
                                        record
                                            [ ( "name", Str p.name )
                                            , ( "params", List (List.map Nile.Encode.param (Maybe.withDefault [] p.params)) )
                                            , ( "pipeline", Maybe.withDefault Null (Maybe.map (\elems -> List (List.map Nile.Encode.pipelineElem elems)) (pipelineBody p)) )
                                            ]

                                    else
                                        Null

                                Nothing ->
                                    Null
                        )
                  )
                , ( "isStream", pure1 (\t -> Bool (Maybe.withDefault False (Maybe.map (isProcessType d) (Nile.Decode.type_ t)))) )
                ]

        insert =
            pure3
                (\env name v ->
                    case env of
                        Rec bound ->
                            Rec (Dict.insert (text name) v bound)

                        _ ->
                            env
                )
    in
    Dict.union
        (Dict.fromList
            [ ( "P", program )
            , ( "R", Shape.encode Real )
            , ( "empty", Rec Dict.empty )
            , ( "bind", insert )
            , ( "noProcs", Rec Dict.empty )
            , ( "bindProc", insert )
            , ( "lookupProc"
              , pure2
                    (\procs name ->
                        case procs of
                            Rec bound ->
                                Maybe.withDefault Null (Dict.get (text name) bound)

                            _ ->
                                Null
                    )
              )
            ]
        )
        Mooi.Prelude.prelude


call : Mooi.Program Staging -> String -> List V -> Result Error V
call program name args =
    Staged.run (Mooi.global program name |> andThen (\f -> Mooi.call f args))


field : String -> V -> V
field name v =
    case v of
        Rec has ->
            Maybe.withDefault Null (Dict.get name has)

        _ ->
            Null


refused : Result String a -> Result Error a
refused =
    Result.mapError Refused



-- THE SECOND PASS: kernels and pipelines


{-| A process with its sugar written out (sugar.mooi): a scan as the state
it keeps, a window as the token it remembers. The answer has the kernel as
the equations of nile.mooi take it, and what the sugar declared.
-}
desugar : Mooi.Program Staging -> Declared -> A.Process -> Result Error V
desugar sugar d source =
    let
        -- the field names of a record type, for sugar's patterns
        fieldsOf =
            fn1
                (\t ->
                    Meaning.hostFunction
                        (typeOf d t
                            |> Result.map
                                (\shape ->
                                    case shape of
                                        Record _ fields ->
                                            List (List.map (\f -> Str (Maybe.withDefault "" f.name)) fields)

                                        Real ->
                                            List []
                                )
                        )
                )
    in
    call sugar "desugar" [ Nile.Encode.process source, fieldsOf ]


{-| A kernel, staged: with ⇒ statements still in it if it has any.
-}
elabKernel : Loaded -> A.Process -> Stream -> Result Error Ir.Kernel
elabKernel loaded source stream =
    let
        d =
            loaded.declared

        key name what =
            refused (Shape.realField stream.input name what)
    in
    -- Scans and windows are sugar; what they declared is kept, for a back
    -- end that would lower them another way.
    desugar loaded.sugar d source
        |> Result.andThen
            (\desugared ->
                let
                    declared =
                        field "declared" desugared

                    access =
                        case ( field "scan" declared, field "window" declared ) of
                            ( Rec scan, _ ) ->
                                case ( field "op" (Rec scan), field "identity" (Rec scan) ) of
                                    ( Str op, Num identity ) ->
                                        key (text (field "key" (Rec scan))) "scan key" |> Result.map (\at -> Just (Ir.Scan at op identity))

                                    _ ->
                                        Err (Broken "a scan was declared without its operator")

                            ( _, Rec window ) ->
                                case field "key" (Rec window) of
                                    Str name ->
                                        key name "window segment key" |> Result.map (\at -> Just (Ir.Window (Just at)))

                                    _ ->
                                        Ok (Just (Ir.Window Nothing))

                            _ ->
                                Ok Nothing
                in
                access
                    |> Result.andThen
                        (\declaredAccess ->
                            refused (paramGroups d source)
                                |> Result.andThen
                                    (\params ->
                                        Staged.stageKernel loaded.semantics { kernel = field "kernel" desugared, name = source.name, params = params, stream = stream } declaredAccess
                                    )
                        )
            )


{-| A generator's body for the frame interpreter: its parameters live in the
frame, and its prologue's declarations are plain locals.
-}
elabGenerator : Loaded -> A.Process -> Result Error Substitute.Generator
elabGenerator loaded p =
    refused (paramGroups loaded.declared p)
        |> Result.andThen
            (\params ->
                refused (plainStream loaded.declared p.name p.type_)
                    |> Result.andThen
                        (\stream ->
                            Staged.stageGenerator loaded.semantics { prologue = List (List.map Nile.Encode.stmt p.prologue), name = p.name, params = params, stream = stream }
                        )
            )


type alias Visiting =
    { seen : Set String
    , members : List Ir.Kernel
    , generators : List Substitute.Generator
    }


{-| Everything a process can substitute into, however many steps away: the
stream processes it may become and the generators it may call.
-}
elabFamily : Loaded -> A.Process -> Result Error (List Ir.Process)
elabFamily loaded p =
    let
        d =
            loaded.declared

        visit root name so =
            so
                |> Result.andThen
                    (\visiting ->
                        if Set.member name visiting.seen then
                            Ok visiting

                        else
                            case Dict.get name d.processes of
                                Nothing ->
                                    Err (Broken ("a mid-stream ⇒ names '" ++ name ++ "', which is no process"))

                                Just k ->
                                    refused (streamOf d k.type_)
                                        |> Result.andThen
                                            (\kstream ->
                                                case kstream of
                                                    Just stream ->
                                                        if Shape.width stream.input /= Shape.width root.input || Shape.width stream.output /= Shape.width root.output then
                                                            Err (Refused ("'" ++ name ++ "' cannot stand in for '" ++ p.name ++ "': stream types differ"))

                                                        else
                                                            Ok stream

                                                    Nothing ->
                                                        Err (Refused ("'" ++ name ++ "' cannot stand in for '" ++ p.name ++ "': stream types differ"))
                                            )
                                        |> Result.andThen
                                            (\stream ->
                                                let
                                                    seen =
                                                        { visiting | seen = Set.insert name visiting.seen }
                                                in
                                                if Set.member name d.generators then
                                                    elabGenerator loaded k |> Result.map (\g -> { seen | generators = seen.generators ++ [ g ] })

                                                else
                                                    elabKernel loaded k stream |> Result.map (\m -> { seen | members = seen.members ++ [ m ] })
                                            )
                                        |> (\visited -> List.foldl (visit root) visited (forwardTargets (processStmts k)))
                    )
    in
    refused (plainStream d p.name p.type_)
        |> Result.andThen
            (\stream ->
                visit stream p.name (Ok { seen = Set.empty, members = [], generators = [] })
                    |> Result.andThen
                        (\visited ->
                            refused (paramGroups d p)
                                |> Result.andThen
                                    (\params ->
                                        Substitute.assembleFamily
                                            { root = p.name
                                            , paramWidth = Shape.paramWidth params
                                            , inputWidth = Shape.width stream.input
                                            , outputWidth = Shape.width stream.output
                                            , members = visited.members
                                            , generators = visited.generators
                                            }
                                    )
                        )
            )


elabPipeline : Loaded -> A.Process -> List A.PipelineElem -> Result Error Ir.Pipeline
elabPipeline loaded p elems =
    refused (plainStream loaded.declared p.name p.type_)
        |> Result.andThen
            (\stream ->
                refused (paramGroups loaded.declared p)
                    |> Result.andThen
                        (\groups ->
                            let
                                ( params, width ) =
                                    Shape.paramEnv groups (\shape at -> Shape.fromSlots shape "param" at)
                            in
                            call loaded.pipelines "pipeline" [ Str p.name, List (List.map Nile.Encode.pipelineElem elems), Rec (Dict.fromList params), Rec Dict.empty, Shape.encode stream.input ]
                                |> Result.andThen (\made -> Result.mapError Broken (Read.stages (field "stages" made)))
                                |> Result.map (\stages -> { name = p.name, paramWidth = width, stages = stages })
                        )
            )


type alias Compiling =
    { processes : List Ir.Process
    , unsupported : List ( String, String )
    , templates : List String
    }


compile : Loaded -> List A.TopLevel -> Result String Compiling
compile loaded decls =
    List.foldl
        (\decl so ->
            case decl of
                A.ProcessDef p ->
                    so
                        |> Result.andThen
                            (\compiling ->
                                let
                                    made =
                                        case kindOf loaded.declared p of
                                            Template ->
                                                Ok Nothing

                                            Family ->
                                                Result.map Just (elabFamily loaded p)

                                            PipelineDefinition body ->
                                                Result.map (\pipeline -> Just [ Ir.PipelineProcess pipeline ]) (elabPipeline loaded p body)

                                            Kernel ->
                                                refused (plainStream loaded.declared p.name p.type_)
                                                    |> Result.andThen (elabKernel loaded p)
                                                    |> Result.andThen Substitute.plainKernel
                                                    |> Result.map (\k -> Just [ Ir.KernelProcess k ])
                                in
                                case made of
                                    Ok Nothing ->
                                        Ok { compiling | templates = compiling.templates ++ [ p.name ] }

                                    Ok (Just processes) ->
                                        Ok { compiling | processes = compiling.processes ++ processes }

                                    Err (Refused reason) ->
                                        Ok { compiling | unsupported = compiling.unsupported ++ [ ( p.name, reason ) ] }

                                    Err (Broken reason) ->
                                        Err ("'" ++ p.name ++ "': " ++ reason)
                            )

                _ ->
                    so
        )
        (Ok { processes = [], unsupported = [], templates = [] })
        decls


stageNames : List Ir.Stage -> List String
stageNames stages =
    List.concatMap
        (\s ->
            case s of
                Ir.Named name _ ->
                    [ name ]

                Ir.DupCat a b ->
                    stageNames a ++ stageNames b

                Ir.DupZip a b ->
                    stageNames a ++ stageNames b

                _ ->
                    []
        )
        stages


{-| A pipeline is only as good as its stages: one that names a process that
did not compile is unsupported too, and so on outward.
-}
dropBroken : List Ir.Process -> Set String -> List ( String, String ) -> ( Set String, List ( String, String ) )
dropBroken processes compiled unsupported =
    let
        ( after, dropped ) =
            List.foldl
                (\process ( have, gone ) ->
                    case process of
                        Ir.PipelineProcess p ->
                            if Set.member p.name have then
                                case List.filter (\n -> not (Set.member n have)) (stageNames p.stages) of
                                    missing :: _ ->
                                        ( Set.remove p.name have, gone ++ [ ( p.name, "uses '" ++ missing ++ "', which did not compile" ) ] )

                                    [] ->
                                        ( have, gone )

                            else
                                ( have, gone )

                        _ ->
                            ( have, gone )
                )
                ( compiled, [] )
                processes
    in
    if List.isEmpty dropped then
        ( compiled, unsupported )

    else
        dropBroken processes after (unsupported ++ dropped)


elaborate : Sources -> List A.Module -> Result String Outcome
elaborate sources modules =
    let
        decls =
            List.concat modules
    in
    declare decls
        |> Result.andThen
            (\declared ->
                Staged.load { values = sources.values, nile = sources.nile } (programInfo declared)
                    |> Result.andThen
                        (\semantics ->
                            Result.map2
                                (\sugar pipelines -> { declared = declared, semantics = semantics, sugar = sugar, pipelines = pipelines })
                                (Mooi.load sources.sugar Mooi.Prelude.prelude)
                                (Mooi.load (sources.values ++ "\n" ++ sources.pipelines) (pipelineHost declared semantics))
                        )
            )
        |> Result.andThen
            (\loaded ->
                let
                    d =
                        loaded.declared

                    -- A process type with parameters is a process the host supplies:
                    -- its signature is all Nile knows.
                    hosts =
                        all
                            (\decl ->
                                case decl of
                                    A.ProcessTypeDef name (Just params) t ->
                                        Result.map2
                                            (\stream groups -> Just ( { name = name, paramWidth = Shape.paramWidth groups, inputWidth = Shape.width stream.input, outputWidth = Shape.width stream.output }, groups ))
                                            (plainStream d name t)
                                            (all (\g -> resolve d.types Nothing g.type_ |> Result.map (ParamGroup g.names)) params)

                                    _ ->
                                        Ok Nothing
                            )
                            decls
                            |> Result.map (List.filterMap identity)

                    signature groups =
                        List.concatMap (\g -> List.map (\n -> ( n, Shape.width g.shape )) g.names) groups

                    asDeclared nameOf declared =
                        inOrder decls nameOf declared

                    typeNamed decl =
                        case decl of
                            A.TypeDef name _ ->
                                Just name

                            _ ->
                                Nothing
                in
                hosts
                    |> Result.andThen
                        (\host ->
                            compile loaded decls
                                |> Result.map
                                    (\compiling ->
                                        let
                                            ( compiled, unsupported ) =
                                                dropBroken compiling.processes
                                                    (Set.fromList (List.map Ir.processName compiling.processes ++ List.map (\( h, _ ) -> h.name) host))
                                                    compiling.unsupported
                                        in
                                        { ir =
                                            { processes = List.filter (\p -> Set.member (Ir.processName p) compiled) compiling.processes
                                            , host = List.map Tuple.first host
                                            , signatures =
                                                List.map (\( h, groups ) -> ( h.name, signature groups )) host
                                                    ++ List.filterMap
                                                        (\( name, p ) ->
                                                            if Set.member name compiled then
                                                                Result.toMaybe (paramGroups d p) |> Maybe.map (\groups -> ( name, signature groups ))

                                                            else
                                                                Nothing
                                                        )
                                                        (asDeclared processNamed d.processes)
                                            , types =
                                                List.filterMap
                                                    (\( name, shape ) ->
                                                        case shape of
                                                            Record _ _ ->
                                                                Just ( name, Shape.tokenLayout shape )

                                                            Real ->
                                                                Nothing
                                                    )
                                                    (asDeclared typeNamed d.types)
                                            }
                                        , unsupported = unsupported
                                        , templates = compiling.templates
                                        }
                                    )
                        )
            )


{-| What was declared, in the order the program first names each.
-}
inOrder : List A.TopLevel -> (A.TopLevel -> Maybe String) -> Dict String a -> List ( String, a )
inOrder decls nameOf declared =
    List.filterMap nameOf decls
        |> List.foldl
            (\name ( seen, names ) ->
                if Set.member name seen then
                    ( seen, names )

                else
                    ( Set.insert name seen, name :: names )
            )
            ( Set.empty, [] )
        |> Tuple.second
        |> List.reverse
        |> List.filterMap (\name -> Dict.get name declared |> Maybe.map (Tuple.pair name))


processNamed : A.TopLevel -> Maybe String
processNamed decl =
    case decl of
        A.ProcessDef p ->
            Just p.name

        _ ->
            Nothing



-- FOR ANOTHER READING


{-| A kernel as the equations of nile.mooi take it: its syntax with the
sugar written out, its parameters and its stream types. The syntax is plain
data, so a reader with any host can have it (Mooi.plain).
-}
type alias Context =
    { kernel : Value ()
    , params : List ParamGroup
    , stream : Stream
    }


{-| For whoever would read Nile's meaning another way than the compiler
does (Umgeni.Concrete reads it with numbers): what the equations ask of
the program, and every kernel, in the order declared. `everything` asks
for the processes with a ⇒ mid-stream too, and for those that only emit
and then pass their input on. Pipelines and templates are not kernels. A
kernel beyond what is supported is left out.
-}
contexts : Sources -> Bool -> List A.Module -> Result String { program : Meaning.ProgramInfo, kernels : List ( String, Context ) }
contexts sources everything modules =
    let
        decls =
            List.concat modules

        wanted d p =
            case kindOf d p of
                Kernel ->
                    everything || not (Set.member p.name d.generators)

                Family ->
                    everything

                _ ->
                    False

        context sugar d p =
            case streamOf d p.type_ of
                Err why ->
                    Err why

                Ok Nothing ->
                    Ok Nothing

                Ok (Just stream) ->
                    if not (wanted d p) then
                        Ok Nothing

                    else
                        case Result.map2 Tuple.pair (desugar sugar d p) (refused (paramGroups d p)) of
                            Ok ( desugared, params ) ->
                                Ok (Just ( p.name, { kernel = Mooi.plain (field "kernel" desugared), params = params, stream = stream } ))

                            Err (Refused _) ->
                                Ok Nothing

                            Err (Broken why) ->
                                Err ("'" ++ p.name ++ "': " ++ why)
    in
    Result.map2 Tuple.pair (declare decls) (Mooi.load sources.sugar Mooi.Prelude.prelude)
        |> Result.andThen
            (\( d, sugar ) ->
                all (\( _, p ) -> context sugar d p) (inOrder decls processNamed d.processes)
                    |> Result.map (\found -> { program = programInfo d, kernels = List.filterMap identity found })
            )

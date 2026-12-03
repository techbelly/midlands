module Umgeni.Elaborate.Declared exposing
    ( Declared
    , Kind(..)
    , declare
    , forwardTargets
    , isProcessType
    , isTemplate
    , kindOf
    , paramGroup
    , paramGroups
    , pipelineBody
    , plainStream
    , processStatements
    , processesInOrder
    , refused
    , shapeOf
    , streamOf
    , typesInOrder
    )

{-| What a program declares: its types, operators and processes, by name.

Declarations are gathered first, all of them, so that a definition can name
anything in the program wherever it is written. Then there are the
questions the rest of elaboration asks of what was gathered: the shape of a
type, a process's stream types and parameters, and what kind of process a
definition is.

-}

import Dict exposing (Dict)
import Mooi exposing (Error(..))
import Nile.Ast as A
import Set exposing (Set)
import Umgeni.Meaning exposing (OpEntry)
import Umgeni.Results as Results
import Umgeni.Shape as Shape exposing (ParamGroup, Shape(..), Stream)


type alias Declared =
    { types : Dict String Shape
    , ops : Dict String OpEntry
    , streams : Dict String (Maybe Stream) -- every process and process type; Nothing: not a plain stream
    , processes : Dict String A.Process
    , generators : Set String -- no ∀: emit a finite sequence, then pass input through
    }



-- GATHERING


{-| Types first, since everything else is written in terms of them.
-}
declare : List A.TopLevel -> Result String Declared
declare declarations =
    Results.fold declareType Dict.empty declarations
        |> Result.andThen (\types -> Results.fold declareOther (nothingBut types) declarations)
        |> Result.map classifyGenerators


declareType : A.TopLevel -> Dict String Shape -> Result String (Dict String Shape)
declareType declaration types =
    case declaration of
        A.TypeDef name type_ ->
            resolve types (Just name) type_ |> Result.map (\shape -> Dict.insert name shape types)

        _ ->
            Ok types


nothingBut : Dict String Shape -> Declared
nothingBut types =
    { types = types, ops = Dict.empty, streams = Dict.empty, processes = Dict.empty, generators = Set.empty }


declareOther : A.TopLevel -> Declared -> Result String Declared
declareOther declaration declared =
    case declaration of
        A.TypeDef _ _ ->
            Ok declared

        A.Operator definition ->
            operator declared definition
                |> Result.map (\entry -> { declared | ops = Dict.insert (opKey definition) entry declared.ops })

        A.ProcessTypeDef name _ type_ ->
            streamOf declared type_
                |> Result.map (\stream -> { declared | streams = Dict.insert name stream declared.streams })

        A.ProcessDef process ->
            streamOf declared process.type_
                |> Result.map
                    (\stream ->
                        { declared
                            | streams = Dict.insert process.name stream declared.streams
                            , processes = Dict.insert process.name process declared.processes
                        }
                    )


operator : Declared -> A.OpDef -> Result String OpEntry
operator declared definition =
    let
        param { name, type_ } =
            shapeOf declared type_ |> Result.map (\shape -> { name = name, shape = shape })
    in
    Result.map2 (\params result -> { params = params, result = result, body = definition.body })
        (Results.traverse param definition.params)
        (shapeOf declared definition.resultType)


opKey : A.OpDef -> String
opKey definition =
    case ( definition.fixity, definition.closeOp ) of
        ( A.Infix, _ ) ->
            definition.op

        ( A.Prefix, _ ) ->
            definition.op ++ "_"

        ( A.Outfix, close ) ->
            definition.op ++ "_" ++ Maybe.withDefault "" close


{-| Generators: no ∀ and no flush body, substituting only into generators.
The greatest such set, so that generators that call one another qualify.
-}
classifyGenerators : Declared -> Declared
classifyGenerators declared =
    let
        candidates =
            Dict.filter (\_ process -> List.isEmpty process.forAlls && List.isEmpty process.flush) declared.processes
                |> Dict.keys
                |> Set.fromList
    in
    { declared | generators = callingOnlyOneAnother declared.processes candidates }


callingOnlyOneAnother : Dict String A.Process -> Set String -> Set String
callingOnlyOneAnother processes candidates =
    let
        staysWithin name =
            case Dict.get name processes of
                Just process ->
                    List.all (\target -> Set.member target candidates) (forwardTargets (processStatements process))

                Nothing ->
                    False

        kept =
            Set.filter staysWithin candidates
    in
    if Set.size kept == Set.size candidates then
        candidates

    else
        callingOnlyOneAnother processes kept



-- TYPES AND SIGNATURES


shapeOf : Declared -> A.Type -> Result String Shape
shapeOf declared type_ =
    resolve declared.types Nothing type_


{-| A type's shape. A type being declared gives its name to the record it
is; any other record or tuple has none.
-}
resolve : Dict String Shape -> Maybe String -> A.Type -> Result String Shape
resolve types name type_ =
    case type_ of
        A.NamedType "Real" ->
            Ok Real

        A.NamedType other ->
            Result.fromMaybe ("unknown type '" ++ other ++ "'") (Dict.get other types)

        A.TupleType elements ->
            Results.traverse (resolve types Nothing) elements
                |> Result.map (\shapes -> Record name (List.map (Shape.Field Nothing) shapes))

        A.RecordType groups ->
            Results.traverse (fieldGroup types) groups
                |> Result.map (\fields -> Record name (List.concat fields))


fieldGroup : Dict String Shape -> A.Param -> Result String (List Shape.Field)
fieldGroup types group =
    resolve types Nothing group.type_
        |> Result.map (\shape -> List.map (\name -> Shape.Field (Just name) shape) group.names)


{-| A process type's stream types, or nothing when it is not a plain stream.
-}
streamOf : Declared -> A.ProcessType -> Result String (Maybe Stream)
streamOf declared type_ =
    case type_ of
        A.StreamType input output ->
            Result.map2 (\inputShape outputShape -> Just (Stream inputShape outputShape))
                (shapeOf declared input)
                (shapeOf declared output)

        A.NamedProcess name ->
            Ok (Maybe.withDefault Nothing (Dict.get name declared.streams))


{-| The stream types a process must have to be elaborated.
-}
plainStream : Declared -> String -> A.ProcessType -> Result String Stream
plainStream declared name type_ =
    streamOf declared type_
        |> Result.andThen (Result.fromMaybe ("'" ++ name ++ "' does not have a plain stream type"))


{-| A process type names a process: the parameter that makes a template.
-}
isProcessType : Declared -> A.Type -> Bool
isProcessType declared type_ =
    case type_ of
        A.NamedType name ->
            Dict.member name declared.streams

        _ ->
            False


paramGroup : Declared -> A.Param -> Result String ParamGroup
paramGroup declared group =
    shapeOf declared group.type_ |> Result.map (ParamGroup group.names)


{-| A kernel's parameters, by group, with their shapes. A parameter that
is a process makes a template, which is no kernel.
-}
paramGroups : Declared -> A.Process -> Result String (List ParamGroup)
paramGroups declared process =
    let
        valueGroup group =
            case ( isProcessType declared group.type_, group.type_ ) of
                ( True, A.NamedType typeName ) ->
                    Err
                        ("'"
                            ++ process.name
                            ++ "' takes a process-typed parameter ('"
                            ++ typeName
                            ++ "'); higher-order processes are not yet supported"
                        )

                _ ->
                    paramGroup declared group
    in
    Results.traverse valueGroup (Maybe.withDefault [] process.params)


{-| A complaint about the program, not about the compiler: the process is
left out, with the reason, and the rest of the library compiles.
-}
refused : Result String a -> Result Error a
refused =
    Result.mapError Refused



-- WHAT KIND OF PROCESS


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
kindOf declared process =
    if isTemplate declared process then
        Template

    else
        case pipelineBody process of
            Just body ->
                PipelineDefinition body

            Nothing ->
                if hasForward (processStatements process) then
                    Family

                else
                    Kernel


isTemplate : Declared -> A.Process -> Bool
isTemplate declared process =
    List.any (\group -> isProcessType declared group.type_) (Maybe.withDefault [] process.params)


{-| A body that is just `⇒ pipeline` is a pipeline definition: that pipeline.
-}
pipelineBody : A.Process -> Maybe (List A.PipelineElem)
pipelineBody process =
    case ( process.prologue, process.forAlls, process.flush ) of
        ( [ A.Forward pipeline ], [], [] ) ->
            Just pipeline

        _ ->
            Nothing


processStatements : A.Process -> List A.Statement
processStatements process =
    process.prologue ++ List.concatMap .body process.forAlls ++ process.flush


{-| Every statement, with those nested in the branches of an if.
-}
allStatements : List A.Statement -> List A.Statement
allStatements statements =
    List.concatMap
        (\statement ->
            case statement of
                A.If _ then_ else_ ->
                    statement :: allStatements then_ ++ allStatements (Maybe.withDefault [] else_)

                _ ->
                    [ statement ]
        )
        statements


forwards : List A.Statement -> List (List A.PipelineElem)
forwards statements =
    List.filterMap
        (\statement ->
            case statement of
                A.Forward pipeline ->
                    Just pipeline

                _ ->
                    Nothing
        )
        (allStatements statements)


hasForward : List A.Statement -> Bool
hasForward statements =
    not (List.isEmpty (forwards statements))


{-| The processes a statement list substitutes into.
-}
forwardTargets : List A.Statement -> List String
forwardTargets statements =
    List.concat (forwards statements)
        |> List.filterMap
            (\element ->
                case element of
                    A.StageApp name _ ->
                        Just name

                    A.StageRef name ->
                        Just name

                    _ ->
                        Nothing
            )



-- IN THE ORDER WRITTEN


processesInOrder : List A.TopLevel -> Declared -> List A.Process
processesInOrder declarations declared =
    List.filterMap (\name -> Dict.get name declared.processes) (namesInOrder processNamed declarations)


typesInOrder : List A.TopLevel -> Declared -> List { name : String, shape : Shape }
typesInOrder declarations declared =
    List.filterMap
        (\name -> Dict.get name declared.types |> Maybe.map (\shape -> { name = name, shape = shape }))
        (namesInOrder typeNamed declarations)


{-| The names declared, each once, in the order the program first has them.
-}
namesInOrder : (A.TopLevel -> Maybe String) -> List A.TopLevel -> List String
namesInOrder nameOf declarations =
    List.foldl
        (\name names ->
            if List.member name names then
                names

            else
                names ++ [ name ]
        )
        []
        (List.filterMap nameOf declarations)


processNamed : A.TopLevel -> Maybe String
processNamed declaration =
    case declaration of
        A.ProcessDef process ->
            Just process.name

        _ ->
            Nothing


typeNamed : A.TopLevel -> Maybe String
typeNamed declaration =
    case declaration of
        A.TypeDef name _ ->
            Just name

        _ ->
            Nothing

module Umgeni.Ir exposing (Access(..), Host, Kernel, Module, Pipeline, Process(..), ScalarExpr(..), Stage(..), Stmt(..), decodeExpr, decodeStages, decodeStmts, encodeModule, mapLeaves)

{-| The IR: a library's processes, each a kernel (state, a prologue, a body
for each token and a flush, all in scalar statements) or a pipeline (stages
by name with their arguments, or builtins that need the whole stream).
Inside a kernel everything is scalars: records are gone, a token is so many
Reals.

Staging (Umgeni.Staged) leaves the IR as the plain data the equations made;
`decode…` reads that into these types, and `encodeModule` writes a module
out as plain data again.

-}

import Dict exposing (Dict)
import Mooi exposing (Value(..))


type ScalarExpr
    = Const Float
    | Param Int
    | State Int
    | Input Int
    | Local String
    | Bin String ScalarExpr ScalarExpr
    | Un String ScalarExpr
    | Select ScalarExpr ScalarExpr ScalarExpr


type Stmt
    = Let String ScalarExpr
    | Assign String ScalarExpr
    | If ScalarExpr (List Stmt) (List Stmt)
    | Emit (List ScalarExpr)
    | Feed (List ScalarExpr)
    | SetState Int ScalarExpr
    | Forward (List (Maybe ( String, List ScalarExpr ))) -- a mid-stream ⇒, as staging leaves it: gone before a kernel is done


type alias Kernel =
    { name : String
    , paramWidth : Int
    , inputWidth : Int
    , outputWidth : Int
    , stateInit : List ScalarExpr
    , prologue : List Stmt
    , body : List Stmt
    , flush : List Stmt
    , access : Maybe Access
    }


{-| What a kernel was written with, for a back end that would lower it
another way: a running reduction within key groups, or a window.
-}
type Access
    = Scan Int String Float -- the key's offset, the operator, its identity
    | Window (Maybe Int) -- the segment key's offset, if segmented


type alias Pipeline =
    { name : String
    , paramWidth : Int
    , stages : List Stage
    }


type Stage
    = Named String (List (List ScalarExpr))
    | SortBy (List Int)
    | Identity
    | Reverse
    | DupCat (List Stage) (List Stage)
    | DupZip (List Stage) (List Stage)
    | GroupBy (List Int) Bool
    | ReduceBy Int (List Int) (List ( Int, ScalarExpr ))


type Process
    = KernelProcess Kernel
    | PipelineProcess Pipeline


{-| A process the host supplies, known by its signature alone.
-}
type alias Host =
    { name : String
    , paramWidth : Int
    , inputWidth : Int
    , outputWidth : Int
    }


type alias Module =
    { processes : List Process
    , host : List Host
    , signatures : List ( String, List ( String, Int ) ) -- each process's parameters by name, with their widths
    , types : List ( String, ( Int, List ( String, ( Int, Int ) ) ) ) -- each named record's layout
    }


{-| An expression with each leaf (not an operation) replaced.
-}
mapLeaves : (ScalarExpr -> ScalarExpr) -> ScalarExpr -> ScalarExpr
mapLeaves leaf e =
    case e of
        Bin op a b ->
            Bin op (mapLeaves leaf a) (mapLeaves leaf b)

        Un op a ->
            Un op (mapLeaves leaf a)

        Select c t f ->
            Select (mapLeaves leaf c) (mapLeaves leaf t) (mapLeaves leaf f)

        _ ->
            leaf e



-- FROM PLAIN DATA


field : String -> Dict String (Value s) -> Value s
field name has =
    Maybe.withDefault Null (Dict.get name has)


int : Value s -> Result String Int
int v =
    case v of
        Num n ->
            Ok (round n)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a whole number should be")


text : Value s -> Result String String
text v =
    case v of
        Str s ->
            Ok s

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a name should be")


listOf : (Value s -> Result String a) -> Value s -> Result String (List a)
listOf item v =
    case v of
        List values ->
            List.foldr (\x rest -> Result.map2 (::) (item x) rest) (Ok []) values

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a list should be")


decodeExpr : Value s -> Result String ScalarExpr
decodeExpr v =
    case v of
        Rec has ->
            case field "k" has of
                Str "const" ->
                    case field "value" has of
                        Num n ->
                            Ok (Const n)

                        other ->
                            Err ("a constant is " ++ Mooi.describe other)

                Str "param" ->
                    Result.map Param (int (field "index" has))

                Str "state" ->
                    Result.map State (int (field "index" has))

                Str "input" ->
                    Result.map Input (int (field "index" has))

                Str "local" ->
                    Result.map Local (text (field "name" has))

                Str "bin" ->
                    Result.map3 Bin (text (field "op" has)) (decodeExpr (field "a" has)) (decodeExpr (field "b" has))

                Str "un" ->
                    Result.map2 Un (text (field "op" has)) (decodeExpr (field "a" has))

                Str "select" ->
                    Result.map3 Select (decodeExpr (field "cond" has)) (decodeExpr (field "then" has)) (decodeExpr (field "else" has))

                other ->
                    Err ("no scalar expression is a " ++ Mooi.describe other)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a scalar expression should be")


decodeStmts : List (Value s) -> Result String (List Stmt)
decodeStmts values =
    List.foldr (\x rest -> Result.map2 (::) (decodeStmt x) rest) (Ok []) values


decodeStmt : Value s -> Result String Stmt
decodeStmt v =
    case v of
        Rec has ->
            case field "k" has of
                Str "let" ->
                    Result.map2 Let (text (field "name" has)) (decodeExpr (field "expr" has))

                Str "assign" ->
                    Result.map2 Assign (text (field "name" has)) (decodeExpr (field "expr" has))

                Str "if" ->
                    Result.map3 If (decodeExpr (field "cond" has)) (listOf decodeStmt (field "then" has)) (listOf decodeStmt (field "else" has))

                Str "emit" ->
                    Result.map Emit (listOf decodeExpr (field "values" has))

                Str "feed" ->
                    Result.map Feed (listOf decodeExpr (field "values" has))

                Str "setState" ->
                    Result.map2 SetState (int (field "index" has)) (decodeExpr (field "expr" has))

                Str "forward" ->
                    Result.map Forward (listOf decodeForwarded (field "stages" has))

                other ->
                    Err ("no statement is a " ++ Mooi.describe other)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a statement should be")


decodeForwarded : Value s -> Result String (Maybe ( String, List ScalarExpr ))
decodeForwarded v =
    case v of
        Null ->
            Ok Nothing

        Rec has ->
            Result.map2 (\name args -> Just ( name, args )) (text (field "name" has)) (listOf decodeExpr (field "args" has))

        _ ->
            Err "a stage of a mid-stream ⇒ is neither a process nor (→)"


decodeStages : Value s -> Result String (List Stage)
decodeStages =
    listOf decodeStage


decodeStage : Value s -> Result String Stage
decodeStage v =
    case v of
        Rec has ->
            case field "k" has of
                Str "stage" ->
                    Result.map2 Named (text (field "name" has)) (listOf (listOf decodeExpr) (field "args" has))

                Str "sortBy" ->
                    Result.map SortBy (listOf int (field "keyIndexes" has))

                Str "identity" ->
                    Ok Identity

                Str "reverse" ->
                    Ok Reverse

                Str "dupCat" ->
                    branches DupCat (field "branches" has)

                Str "dupZip" ->
                    branches DupZip (field "branches" has)

                Str "groupBy" ->
                    Result.map2 GroupBy (listOf int (field "keyIndexes" has)) (Ok (Mooi.truthy (field "stable" has)))

                Str "reduceBy" ->
                    Result.map3 ReduceBy
                        (int (field "width" has))
                        (listOf int (field "keyIndexes" has))
                        (listOf
                            (\f ->
                                case f of
                                    Rec reduced ->
                                        Result.map2 Tuple.pair (int (field "index" reduced)) (decodeExpr (field "op" reduced))

                                    _ ->
                                        Err "a reduced field is not a record"
                            )
                            (field "fields" has)
                        )

                other ->
                    Err ("no stage is a " ++ Mooi.describe other)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a stage should be")


branches : (List Stage -> List Stage -> Stage) -> Value s -> Result String Stage
branches make v =
    case v of
        List [ a, b ] ->
            Result.map2 make (decodeStages a) (decodeStages b)

        _ ->
            Err "a stage that duplicates its input wants two branches"



-- TO PLAIN DATA


node : String -> List ( String, Value s ) -> Value s
node k fields =
    Rec (Dict.fromList (( "k", Str k ) :: fields))


record : List ( String, Value s ) -> Value s
record fields =
    Rec (Dict.fromList fields)


whole : Int -> Value s
whole n =
    Num (toFloat n)


encodeExpr : ScalarExpr -> Value s
encodeExpr e =
    case e of
        Const value ->
            node "const" [ ( "value", Num value ) ]

        Param index ->
            node "param" [ ( "index", whole index ) ]

        State index ->
            node "state" [ ( "index", whole index ) ]

        Input index ->
            node "input" [ ( "index", whole index ) ]

        Local name ->
            node "local" [ ( "name", Str name ) ]

        Bin op a b ->
            node "bin" [ ( "op", Str op ), ( "a", encodeExpr a ), ( "b", encodeExpr b ) ]

        Un op a ->
            node "un" [ ( "op", Str op ), ( "a", encodeExpr a ) ]

        Select c t f ->
            node "select" [ ( "cond", encodeExpr c ), ( "then", encodeExpr t ), ( "else", encodeExpr f ) ]


exprs : List ScalarExpr -> Value s
exprs es =
    List (List.map encodeExpr es)


encodeStmt : Stmt -> Value s
encodeStmt st =
    case st of
        Let name e ->
            node "let" [ ( "name", Str name ), ( "expr", encodeExpr e ) ]

        Assign name e ->
            node "assign" [ ( "name", Str name ), ( "expr", encodeExpr e ) ]

        If c t f ->
            node "if" [ ( "cond", encodeExpr c ), ( "then", List (List.map encodeStmt t) ), ( "else", List (List.map encodeStmt f) ) ]

        Emit values ->
            node "emit" [ ( "values", exprs values ) ]

        Feed values ->
            node "feed" [ ( "values", exprs values ) ]

        SetState index e ->
            node "setState" [ ( "index", whole index ), ( "expr", encodeExpr e ) ]

        Forward stages ->
            node "forward"
                [ ( "stages"
                  , List
                        (List.map
                            (\stage ->
                                case stage of
                                    Nothing ->
                                        Null

                                    Just ( name, args ) ->
                                        record [ ( "name", Str name ), ( "args", exprs args ) ]
                            )
                            stages
                        )
                  )
                ]


encodeStage : Stage -> Value s
encodeStage stage =
    case stage of
        Named name args ->
            node "stage" [ ( "name", Str name ), ( "args", List (List.map exprs args) ) ]

        SortBy keys ->
            node "sortBy" [ ( "keyIndexes", List (List.map whole keys) ) ]

        Identity ->
            node "identity" []

        Reverse ->
            node "reverse" []

        DupCat a b ->
            node "dupCat" [ ( "branches", List [ List (List.map encodeStage a), List (List.map encodeStage b) ] ) ]

        DupZip a b ->
            node "dupZip" [ ( "branches", List [ List (List.map encodeStage a), List (List.map encodeStage b) ] ) ]

        GroupBy keys stable ->
            node "groupBy" [ ( "keyIndexes", List (List.map whole keys) ), ( "stable", Bool stable ) ]

        ReduceBy width keys fields ->
            node "reduceBy"
                [ ( "width", whole width )
                , ( "keyIndexes", List (List.map whole keys) )
                , ( "fields", List (List.map (\( index, op ) -> record [ ( "index", whole index ), ( "op", encodeExpr op ) ]) fields) )
                ]


encodeProcess : Process -> Value s
encodeProcess process =
    case process of
        KernelProcess k ->
            node "kernel"
                ([ ( "name", Str k.name )
                 , ( "paramWidth", whole k.paramWidth )
                 , ( "inputWidth", whole k.inputWidth )
                 , ( "outputWidth", whole k.outputWidth )
                 , ( "stateInit", exprs k.stateInit )
                 , ( "prologue", List (List.map encodeStmt k.prologue) )
                 , ( "body", List (List.map encodeStmt k.body) )
                 , ( "flush", List (List.map encodeStmt k.flush) )
                 ]
                    ++ (case k.access of
                            Nothing ->
                                []

                            Just (Scan key op identity) ->
                                [ ( "access", record [ ( "scan", record [ ( "key", whole key ), ( "op", Str op ), ( "identity", Num identity ) ] ) ] ) ]

                            Just (Window key) ->
                                [ ( "access", record [ ( "window", record [ ( "key", Maybe.withDefault Null (Maybe.map whole key) ) ] ) ] ) ]
                       )
                )

        PipelineProcess p ->
            node "pipeline" [ ( "name", Str p.name ), ( "paramWidth", whole p.paramWidth ), ( "stages", List (List.map encodeStage p.stages) ) ]


encodeModule : Module -> Value s
encodeModule m =
    record
        [ ( "processes", List (List.map encodeProcess m.processes) )
        , ( "host"
          , List
                (List.map
                    (\h -> record [ ( "name", Str h.name ), ( "paramWidth", whole h.paramWidth ), ( "inputWidth", whole h.inputWidth ), ( "outputWidth", whole h.outputWidth ) ])
                    m.host
                )
          )
        , ( "signatures"
          , record (List.map (\( name, params ) -> ( name, List (List.map (\( n, w ) -> record [ ( "name", Str n ), ( "width", whole w ) ]) params) )) m.signatures)
          )
        , ( "types"
          , record
                (List.map
                    (\( name, ( width, fields ) ) ->
                        ( name
                        , record
                            [ ( "width", whole width )
                            , ( "fields", record (List.map (\( path, ( at, w ) ) -> ( path, record [ ( "at", whole at ), ( "width", whole w ) ] )) fields) )
                            ]
                        )
                    )
                    m.types
                )
          )
        ]

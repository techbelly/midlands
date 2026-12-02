module Umgeni.Ir exposing
    ( Module, Process(..), Kernel, Pipeline, Fused, Host, Access(..)
    , Stage(..), Run(..), FusedStage
    , Stmt(..), ScalarExpr(..)
    , processName, mapKernels, mapRegions, inputWidthOf, paramReads
    , allStmts, stmtExprs, mapStmts, localReads
    , operands, mapOperands, mapLeaves, allNodes, opCount
    , decodeExpr, decodeStages, decodeStmts, encodeModule, encodeProcess
    )

{-| The IR: a library's processes, each a kernel (state, a prologue, a body
for each token and a flush, all in scalar statements) or a pipeline (stages
by name with their arguments, or builtins that need the whole stream).
Inside a kernel everything is scalars: records are gone, a token is so many
Reals.

Fusion (Umgeni.Pass.Fuse) makes of a pipeline a fused one: the pipelines it
names written out in place, and its kernels gathered into runs, each run to
be one piece of generated code.

There is no SSA form and no control-flow graph. Expressions are trees,
control is `if`, and the only names assigned twice are the primed state
locals. That is close enough to JavaScript, WebAssembly and WGSL to be
written out as each.

Staging (Umgeni.Staged) leaves the IR as the plain data the equations made;
`decode…` reads that into these types, and `encodeModule` writes a module
out as plain data again.

-}

import Dict exposing (Dict)
import Mooi exposing (Value(..))
import Set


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
    | TailFeed (List ScalarExpr) -- a feed that nothing follows: simply the stage's next token (Umgeni.Pass.Tail)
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


{-| A pipeline after fusion: nothing in it is a pipeline by name any more.
-}
type alias Fused =
    { name : String
    , paramWidth : Int
    , runs : List Run
    }


{-| Kernels one after another, each handing its tokens straight to the
next; or one of the stages that needs the whole stream (never a `Named`).
-}
type Run
    = Kernels (List FusedStage)
    | Whole Stage


type alias FusedStage =
    { name : String
    , kernel : Kernel
    , args : List (List ScalarExpr) -- the kernel's parameters, over the pipeline's
    }


type Process
    = KernelProcess Kernel
    | PipelineProcess Pipeline
    | FusedProcess Fused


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


processName : Process -> String
processName process =
    case process of
        KernelProcess k ->
            k.name

        PipelineProcess p ->
            p.name

        FusedProcess f ->
            f.name



-- WALKING A MODULE


{-| Every kernel of a module rewritten: by itself, or inside a fused run.
-}
mapKernels : (Kernel -> Kernel) -> Module -> Module
mapKernels f m =
    let
        run r =
            case r of
                Kernels stages ->
                    Kernels (List.map (\st -> { st | kernel = f st.kernel }) stages)

                Whole _ ->
                    r

        process p =
            case p of
                KernelProcess k ->
                    KernelProcess (f k)

                FusedProcess fused ->
                    FusedProcess { fused | runs = List.map run fused.runs }

                PipelineProcess _ ->
                    p
    in
    { m | processes = List.map process m.processes }


{-| A kernel's three regions of statements, each rewritten. They are
separate scopes: a prologue runs once, a body for each token, a flush at
the end.
-}
mapRegions : (List Stmt -> List Stmt) -> Kernel -> Kernel
mapRegions f k =
    { k | prologue = f k.prologue, body = f k.body, flush = f k.flush }


{-| How wide a fused pipeline's input is: its first kernel says, or the
reduction it starts with.
-}
inputWidthOf : Fused -> Maybe Int
inputWidthOf fused =
    List.filterMap
        (\run ->
            case run of
                Kernels (first :: _) ->
                    Just first.kernel.inputWidth

                Whole (ReduceBy width _ _) ->
                    Just width

                _ ->
                    Nothing
        )
        fused.runs
        |> List.head


{-| The parameter slots a run reads, in order. A run's output depends on
its input and these alone, which is what lets a runtime keep it between
runs.
-}
paramReads : Run -> List Int
paramReads run =
    let
        ofExpr e =
            List.filterMap
                (\part ->
                    case part of
                        Param index ->
                            Just index

                        _ ->
                            Nothing
                )
                (allNodes e)

        ofStage stage =
            case stage of
                Named _ args ->
                    List.concatMap ofExpr (List.concat args)

                DupCat a b ->
                    List.concatMap ofStage (a ++ b)

                DupZip a b ->
                    List.concatMap ofStage (a ++ b)

                ReduceBy _ _ fields ->
                    List.concatMap (\( _, op ) -> ofExpr op) fields

                _ ->
                    []
    in
    (case run of
        Kernels stages ->
            List.concatMap (\st -> List.concatMap ofExpr (List.concat st.args)) stages

        Whole stage ->
            ofStage stage
    )
        |> Set.fromList
        |> Set.toList



-- WALKING STATEMENTS


{-| Every statement, those inside an `if` after it.
-}
allStmts : List Stmt -> List Stmt
allStmts stmts =
    List.concatMap
        (\st ->
            case st of
                If _ then_ else_ ->
                    st :: allStmts then_ ++ allStmts else_

                _ ->
                    [ st ]
        )
        stmts


{-| The expressions a statement holds itself (an `if` holds its condition;
its branches are statements of their own).
-}
stmtExprs : Stmt -> List ScalarExpr
stmtExprs st =
    case st of
        Let _ e ->
            [ e ]

        Assign _ e ->
            [ e ]

        If cond _ _ ->
            [ cond ]

        Emit values ->
            values

        Feed values ->
            values

        TailFeed values ->
            values

        SetState _ e ->
            [ e ]

        Forward stages ->
            List.concatMap (\stage -> Maybe.withDefault [] (Maybe.map Tuple.second stage)) stages


{-| The same statements with every expression rewritten, in the branches of
an `if` too.
-}
mapStmts : (ScalarExpr -> ScalarExpr) -> List Stmt -> List Stmt
mapStmts f stmts =
    List.map (mapStmt f) stmts


mapStmt : (ScalarExpr -> ScalarExpr) -> Stmt -> Stmt
mapStmt f st =
    case st of
        Let name e ->
            Let name (f e)

        Assign name e ->
            Assign name (f e)

        If cond then_ else_ ->
            If (f cond) (mapStmts f then_) (mapStmts f else_)

        Emit values ->
            Emit (List.map f values)

        Feed values ->
            Feed (List.map f values)

        TailFeed values ->
            TailFeed (List.map f values)

        SetState index e ->
            SetState index (f e)

        Forward stages ->
            Forward (List.map (Maybe.map (Tuple.mapSecond (List.map f))) stages)


{-| How many times each local is read: what tells a pass that a `let` is
dead, or shared, or read just once.
-}
localReads : List Stmt -> Dict String Int
localReads stmts =
    List.foldl
        (\part reads ->
            case part of
                Local name ->
                    Dict.update name (\n -> Just (Maybe.withDefault 0 n + 1)) reads

                _ ->
                    reads
        )
        Dict.empty
        (List.concatMap allNodes (List.concatMap stmtExprs (allStmts stmts)))



-- WALKING EXPRESSIONS


{-| What an operation works on, in order; a leaf has none.
-}
operands : ScalarExpr -> List ScalarExpr
operands e =
    case e of
        Bin _ a b ->
            [ a, b ]

        Un _ a ->
            [ a ]

        Select c t f ->
            [ c, t, f ]

        _ ->
            []


{-| The same operation over each of its operands rewritten; a leaf is left.
-}
mapOperands : (ScalarExpr -> ScalarExpr) -> ScalarExpr -> ScalarExpr
mapOperands f e =
    case e of
        Bin op a b ->
            Bin op (f a) (f b)

        Un op a ->
            Un op (f a)

        Select c t x ->
            Select (f c) (f t) (f x)

        _ ->
            e


{-| Every node of an expression, each before its operands.
-}
allNodes : ScalarExpr -> List ScalarExpr
allNodes e =
    e :: List.concatMap allNodes (operands e)


{-| How many operations are in an expression: what the passes count as
work.
-}
opCount : ScalarExpr -> Int
opCount e =
    case operands e of
        [] ->
            0

        xs ->
            1 + List.sum (List.map opCount xs)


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
                    Result.map
                        (if Mooi.truthy (field "tail" has) then
                            TailFeed

                         else
                            Feed
                        )
                        (listOf decodeExpr (field "values" has))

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

        TailFeed values ->
            node "feed" [ ( "values", exprs values ), ( "tail", Bool True ) ]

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
            encodeKernel k

        PipelineProcess p ->
            node "pipeline" [ ( "name", Str p.name ), ( "paramWidth", whole p.paramWidth ), ( "stages", List (List.map encodeStage p.stages) ) ]

        FusedProcess f ->
            node "fused" [ ( "name", Str f.name ), ( "paramWidth", whole f.paramWidth ), ( "runs", List (List.map encodeRun f.runs) ) ]


encodeRun : Run -> Value s
encodeRun run =
    case run of
        Kernels stages ->
            node "kernels"
                [ ( "stages"
                  , List (List.map (\st -> record [ ( "name", Str st.name ), ( "kernel", encodeKernel st.kernel ), ( "args", List (List.map exprs st.args) ) ]) stages)
                  )
                ]

        Whole stage ->
            encodeStage stage


encodeKernel : Kernel -> Value s
encodeKernel k =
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

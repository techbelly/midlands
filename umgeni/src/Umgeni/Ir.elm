module Umgeni.Ir exposing
    ( Access(..)
    , Call
    , FieldLayout
    , ForwardStage(..)
    , Fused
    , FusedStage
    , Host
    , Kernel
    , Module
    , Pipeline
    , Process(..)
    , RecordLayout
    , Refusal
    , Run(..)
    , ScalarExpr(..)
    , Signature
    , Stage(..)
    , Statement(..)
    , allNodes
    , allStatements
    , calls
    , carried
    , inputWidthOf
    , isMap
    , localReads
    , mapArguments
    , mapKernels
    , mapLeaves
    , mapOperands
    , mapRegions
    , mapStatements
    , opCount
    , operands
    , paramReads
    , processName
    , statementExprs
    )

import Dict exposing (Dict)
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


type Statement
    = Let String ScalarExpr
    | Assign String ScalarExpr
    | If ScalarExpr (List Statement) (List Statement)
    | Emit (List ScalarExpr)
    | Feed (List ScalarExpr)
    | TailFeed (List ScalarExpr)
    | SetState Int ScalarExpr
    | Forward (List ForwardStage)


{-| A stage of a mid-stream ⇒: a process with its arguments, or `(→)`, which passes the stream on.
-}
type ForwardStage
    = Invoke Call
    | PassOn


type alias Call =
    { name : String
    , args : List ScalarExpr
    }


type alias Kernel =
    { name : String
    , paramWidth : Int
    , inputWidth : Int
    , outputWidth : Int
    , stateInit : List ScalarExpr
    , prologue : List Statement
    , body : List Statement
    , flush : List Statement
    , access : Maybe Access
    }


{-| What a kernel was written with: a scan within key groups or a window; a key is a token offset.
-}
type Access
    = Scan { keys : List Int, operator : String, identity : Float }
    | Window (Maybe Int)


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


{-| Kernels each handing its tokens straight to the next; or a stage that needs the whole stream.
-}
type Run
    = Kernels (List FusedStage)
    | Whole Stage


type alias FusedStage =
    { name : String
    , kernel : Kernel
    , args : List (List ScalarExpr)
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


type alias Refusal =
    { name : String
    , reason : String
    }


{-| A process's parameters by name, each with how many numbers it is: what a host needs to call it.
-}
type alias Signature =
    { name : String
    , params : List { name : String, width : Int }
    }


type alias RecordLayout =
    { name : String
    , width : Int
    , fields : List FieldLayout
    }


{-| A field by its path (dotted, for a field of a nested record), and where it starts in the token.
-}
type alias FieldLayout =
    { path : String
    , at : Int
    , width : Int
    }


type alias Module =
    { processes : List Process
    , host : List Host
    , signatures : List Signature
    , types : List RecordLayout
    }


processName : Process -> String
processName process =
    case process of
        KernelProcess kernel ->
            kernel.name

        PipelineProcess pipeline ->
            pipeline.name

        FusedProcess fused ->
            fused.name


{-| Every kernel of a module rewritten: by itself, or inside a fused run.
-}
mapKernels : (Kernel -> Kernel) -> Module -> Module
mapKernels rewrite module_ =
    let
        inRun run =
            case run of
                Kernels stages ->
                    Kernels (List.map (\stage -> { stage | kernel = rewrite stage.kernel }) stages)

                Whole _ ->
                    run

        inProcess process =
            case process of
                KernelProcess kernel ->
                    KernelProcess (rewrite kernel)

                FusedProcess fused ->
                    FusedProcess { fused | runs = List.map inRun fused.runs }

                PipelineProcess _ ->
                    process
    in
    { module_ | processes = List.map inProcess module_.processes }


{-| A kernel's three regions of statements (prologue, body, flush), each rewritten.
-}
mapRegions : (List Statement -> List Statement) -> Kernel -> Kernel
mapRegions rewrite kernel =
    { kernel | prologue = rewrite kernel.prologue, body = rewrite kernel.body, flush = rewrite kernel.flush }


{-| How wide a fused pipeline's input is, as its first run of kernels or its first reduction says.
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


{-| The output slot that is the input slot `key`, untouched, in every `>>` of the body, if one is.
-}
carried : Kernel -> Int -> Maybe Int
carried kernel key =
    let
        emitted statement =
            case statement of
                Emit values ->
                    Just values

                _ ->
                    Nothing

        emits =
            List.filterMap emitted (allStatements kernel.body)

        isKey slot values =
            List.head (List.drop slot values) == Just (Input key)
    in
    if List.isEmpty emits then
        Nothing

    else
        List.filter (\slot -> List.all (isKey slot) emits) (List.range 0 (kernel.outputWidth - 1))
            |> List.head


{-| The parameter slots a run reads, in order.
-}
paramReads : Run -> List Int
paramReads run =
    let
        exprs =
            case run of
                Kernels stages ->
                    List.concatMap (\stage -> List.concat stage.args) stages

                Whole stage ->
                    stageExprs stage
    in
    List.concatMap paramsIn exprs
        |> Set.fromList
        |> Set.toList


stageExprs : Stage -> List ScalarExpr
stageExprs stage =
    case stage of
        Named _ args ->
            List.concat args

        DupCat first second ->
            List.concatMap stageExprs (first ++ second)

        DupZip first second ->
            List.concatMap stageExprs (first ++ second)

        ReduceBy _ _ fields ->
            List.map Tuple.second fields

        _ ->
            []


paramsIn : ScalarExpr -> List Int
paramsIn expr =
    List.filterMap
        (\node ->
            case node of
                Param index ->
                    Just index

                _ ->
                    Nothing
        )
        (allNodes expr)


{-| Every statement, those inside an `if` after it.
-}
allStatements : List Statement -> List Statement
allStatements statements =
    List.concatMap
        (\statement ->
            case statement of
                If _ then_ else_ ->
                    statement :: allStatements then_ ++ allStatements else_

                _ ->
                    [ statement ]
        )
        statements


{-| The expressions a statement holds itself: an `if` holds its condition, and not its branches'.
-}
statementExprs : Statement -> List ScalarExpr
statementExprs statement =
    case statement of
        Let _ value ->
            [ value ]

        Assign _ value ->
            [ value ]

        If condition _ _ ->
            [ condition ]

        Emit values ->
            values

        Feed values ->
            values

        TailFeed values ->
            values

        SetState _ value ->
            [ value ]

        Forward stages ->
            List.concatMap .args (calls stages)


{-| Whether a kernel gives one token for each it takes, and keeps and feeds nothing.
-}
isMap : Kernel -> Bool
isMap aKernel =
    let
        isEmit statement =
            case statement of
                Emit _ ->
                    True

                _ ->
                    False

        keepsOrFeeds statement =
            case statement of
                Feed _ ->
                    True

                TailFeed _ ->
                    True

                Assign _ _ ->
                    True

                SetState _ _ ->
                    True

                _ ->
                    False
    in
    case List.reverse aKernel.body of
        last :: before ->
            (aKernel.access == Nothing)
                && List.isEmpty aKernel.prologue
                && List.isEmpty aKernel.flush
                && isEmit last
                && not (List.any (\statement -> isEmit statement || keepsOrFeeds statement) (allStatements before))

        [] ->
            False


{-| The same statements with every expression rewritten, in the branches of an `if` too.
-}
mapStatements : (ScalarExpr -> ScalarExpr) -> List Statement -> List Statement
mapStatements rewrite statements =
    List.map (mapStatement rewrite) statements


mapStatement : (ScalarExpr -> ScalarExpr) -> Statement -> Statement
mapStatement rewrite statement =
    case statement of
        Let name value ->
            Let name (rewrite value)

        Assign name value ->
            Assign name (rewrite value)

        If condition then_ else_ ->
            If (rewrite condition) (mapStatements rewrite then_) (mapStatements rewrite else_)

        Emit values ->
            Emit (List.map rewrite values)

        Feed values ->
            Feed (List.map rewrite values)

        TailFeed values ->
            TailFeed (List.map rewrite values)

        SetState index value ->
            SetState index (rewrite value)

        Forward stages ->
            Forward (List.map (mapArguments rewrite) stages)


{-| The processes a ⇒ names, in order; `(→)` names none.
-}
calls : List ForwardStage -> List Call
calls stages =
    List.filterMap
        (\stage ->
            case stage of
                Invoke call ->
                    Just call

                PassOn ->
                    Nothing
        )
        stages


mapArguments : (ScalarExpr -> ScalarExpr) -> ForwardStage -> ForwardStage
mapArguments rewrite stage =
    case stage of
        Invoke call ->
            Invoke { call | args = List.map rewrite call.args }

        PassOn ->
            PassOn


localReads : List Statement -> Dict String Int
localReads statements =
    List.foldl
        (\node reads ->
            case node of
                Local name ->
                    Dict.update name (\count -> Just (Maybe.withDefault 0 count + 1)) reads

                _ ->
                    reads
        )
        Dict.empty
        (List.concatMap allNodes (List.concatMap statementExprs (allStatements statements)))


{-| What an operation works on, in order; a leaf has none.
-}
operands : ScalarExpr -> List ScalarExpr
operands expr =
    case expr of
        Bin _ a b ->
            [ a, b ]

        Un _ a ->
            [ a ]

        Select condition then_ else_ ->
            [ condition, then_, else_ ]

        _ ->
            []


{-| The same operation over each of its operands rewritten; a leaf is left.
-}
mapOperands : (ScalarExpr -> ScalarExpr) -> ScalarExpr -> ScalarExpr
mapOperands rewrite expr =
    case expr of
        Bin op a b ->
            Bin op (rewrite a) (rewrite b)

        Un op a ->
            Un op (rewrite a)

        Select condition then_ else_ ->
            Select (rewrite condition) (rewrite then_) (rewrite else_)

        _ ->
            expr


{-| Every node of an expression, each before its operands.
-}
allNodes : ScalarExpr -> List ScalarExpr
allNodes expr =
    expr :: List.concatMap allNodes (operands expr)


opCount : ScalarExpr -> Int
opCount expr =
    case operands expr of
        [] ->
            0

        parts ->
            1 + List.sum (List.map opCount parts)


mapLeaves : (ScalarExpr -> ScalarExpr) -> ScalarExpr -> ScalarExpr
mapLeaves leaf expr =
    case expr of
        Bin op a b ->
            Bin op (mapLeaves leaf a) (mapLeaves leaf b)

        Un op a ->
            Un op (mapLeaves leaf a)

        Select condition then_ else_ ->
            Select (mapLeaves leaf condition) (mapLeaves leaf then_) (mapLeaves leaf else_)

        _ ->
            leaf expr

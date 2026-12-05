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

Two modules beside this one turn it to and from other things.
Umgeni.Ir.Read makes these types of what the equations leave behind when
Nile's meaning is read with symbols (Umgeni.Staged). Umgeni.Ir.Wire writes
a module out as JSON for a host.

-}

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
    | TailFeed (List ScalarExpr) -- a feed that nothing follows: simply the stage's next token (Umgeni.Pass.Tail)
    | SetState Int ScalarExpr
    | Forward (List ForwardStage) -- a mid-stream ⇒, as staging leaves it: gone before a kernel is done


{-| A stage of a mid-stream ⇒: a process with its arguments, or `(→)`,
which passes the stream on as it is.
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


{-| What a kernel was written with, for a back end that would lower it
another way: a running reduction within key groups, or a window. A key is
a field of the token, known by its offset there, and a scan's may be
several fields together.
-}
type Access
    = Scan { keys : List Int, operator : String, identity : Float }
    | Window (Maybe Int) -- the segment key, if segmented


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


{-| A process left out of the library, and why. The rest of the library is
compiled without it.
-}
type alias Refusal =
    { name : String
    , reason : String
    }


{-| A process's parameters by name, each with how many numbers it is: what
a host needs to call it.
-}
type alias Signature =
    { name : String
    , params : List { name : String, width : Int }
    }


{-| A named record type as a token holds it, for a host that makes tokens:
how many numbers wide, and where each named field is.
-}
type alias RecordLayout =
    { name : String
    , width : Int
    , fields : List FieldLayout
    }


{-| A field by its path (dotted, for a field of a nested record): where it
starts in the token, and how wide it is.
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



-- WALKING A MODULE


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


{-| A kernel's three regions of statements, each rewritten. They are
separate scopes: a prologue runs once, a body for each token, a flush at
the end.
-}
mapRegions : (List Statement -> List Statement) -> Kernel -> Kernel
mapRegions rewrite kernel =
    { kernel | prologue = rewrite kernel.prologue, body = rewrite kernel.body, flush = rewrite kernel.flush }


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


{-| The output slot that is the input slot `key`, untouched, in every `>>`
of the body: where the key is to be found by the next stage. None, if no
slot is.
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


{-| The parameter slots a run reads, in order. A run's output depends on
its input and these alone, which is what lets a runtime keep it between
runs.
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


{-| The expressions a stage of a pipeline holds, in its branches too.
-}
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



-- WALKING STATEMENTS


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


{-| The expressions a statement holds itself (an `if` holds its condition;
its branches are statements of their own).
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


{-| The same statements with every expression rewritten, in the branches of
an `if` too.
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


{-| How many times each local is read: what tells a pass that a `let` is
dead, or shared, or read just once.
-}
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



-- WALKING EXPRESSIONS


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


{-| How many operations are in an expression: what the passes count as
work.
-}
opCount : ScalarExpr -> Int
opCount expr =
    case operands expr of
        [] ->
            0

        parts ->
            1 + List.sum (List.map opCount parts)


{-| An expression with each leaf (not an operation) replaced.
-}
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

module Umgeni.Pass.Fuse exposing (fuse)

import Dict exposing (Dict)
import Umgeni.Ir as Ir exposing (FusedStage, Module, Pipeline, Process(..), Run(..), ScalarExpr(..), Stage(..), Statement(..))


{-| Each pipeline with the pipelines it names written out in place and its kernels gathered into runs.
-}
fuse : Module -> Module
fuse m =
    let
        byName =
            Dict.fromList (List.map (\p -> ( Ir.processName p, p )) m.processes)

        process p =
            case p of
                PipelineProcess pipeline ->
                    fusePipeline byName pipeline

                _ ->
                    p
    in
    { m | processes = List.map process m.processes }


fusePipeline : Dict String Process -> Pipeline -> Process
fusePipeline byName p =
    case flatten byName 0 p.stages of
        Nothing ->
            PipelineProcess p

        Just steps ->
            FusedProcess { name = p.name, paramWidth = p.paramWidth, runs = List.reverse (List.foldl gather [] steps) }


{-| A stage with its name looked up: a kernel, or a stage that needs the whole stream.
-}
type Step
    = Kernel FusedStage
    | Barrier Stage


{-| The runs, latest first, with a step added: a kernel joins the kernels before it, a sort the sort.
-}
gather : Step -> List Run -> List Run
gather step runs =
    case ( step, runs ) of
        ( Kernel stage, (Kernels stages) :: before ) ->
            Kernels (stages ++ [ stage ]) :: before

        ( Kernel stage, _ ) ->
            Kernels [ stage ] :: runs

        ( Barrier (SortBy keys), (Whole (SortBy earlier)) :: before ) ->
            Whole (SortBy (keys ++ earlier)) :: before

        ( Barrier stage, _ ) ->
            Whole stage :: runs


{-| The stages with every name looked up, unless one is no kernel or pipeline here, or is too deep.
-}
flatten : Dict String Process -> Int -> List Stage -> Maybe (List Step)
flatten byName depth stages =
    if depth > 8 then
        Nothing

    else
        List.foldr (\stage rest -> Maybe.map2 (++) (flattenStage byName depth stage) rest) (Just []) stages


flattenStage : Dict String Process -> Int -> Stage -> Maybe (List Step)
flattenStage byName depth stage =
    case stage of
        Named name args ->
            case Dict.get name byName of
                Just (KernelProcess kernel) ->
                    Just [ Kernel { name = name, kernel = kernel, args = args } ]

                Just (PipelineProcess inner) ->
                    flatten byName (depth + 1) inner.stages
                        |> Maybe.map (List.map (given (List.concat args)))

                _ ->
                    Nothing

        DupZip first second ->
            Maybe.map2 sideBySide (maps byName depth first) (maps byName depth second)
                |> Maybe.andThen identity
                |> Maybe.map (List.map Kernel)
                |> Maybe.withDefault [ Barrier stage ]
                |> Just

        _ ->
            Just [ Barrier stage ]


{-| The stages as kernels, if every one is a map.
-}
maps : Dict String Process -> Int -> List Stage -> Maybe (List FusedStage)
maps byName depth stages =
    let
        map step =
            case step of
                Kernel one ->
                    if Ir.isMap one.kernel then
                        Just [ one ]

                    else
                        Nothing

                Barrier Identity ->
                    Just []

                Barrier _ ->
                    Nothing
    in
    flatten byName (depth + 1) stages
        |> Maybe.andThen (List.foldr (\step rest -> Maybe.map2 (++) (map step) rest) (Just []))


{-| A zip of two rows of maps as one row: the token twice, the first row on one copy, the second on the other.
-}
sideBySide : List FusedStage -> List FusedStage -> Maybe (List FusedStage)
sideBySide first second =
    let
        row token =
            let
                left =
                    List.head (List.reverse first)
                        |> Maybe.map (\last -> last.kernel.outputWidth)
                        |> Maybe.withDefault token
            in
            twice token :: List.map (carrying 0 token) first ++ List.map (carrying left 0) second
    in
    List.head (first ++ second)
        |> Maybe.map (\one -> row one.kernel.inputWidth)


twice : Int -> FusedStage
twice width =
    { name = "twice"
    , kernel =
        { name = "twice"
        , paramWidth = 0
        , inputWidth = width
        , outputWidth = 2 * width
        , stateInit = []
        , prologue = []
        , body = [ Emit (inputs 0 width ++ inputs 0 width) ]
        , flush = []
        , access = Nothing
        }
    , args = []
    }


inputs : Int -> Int -> List ScalarExpr
inputs from count =
    List.map Input (List.range from (from + count - 1))


{-| A map with slots it passes on untouched: so many before the token it reads, so many after.
-}
carrying : Int -> Int -> FusedStage -> FusedStage
carrying before after stage =
    let
        kernel =
            stage.kernel

        along leaf =
            case leaf of
                Input slot ->
                    Input (slot + before)

                _ ->
                    leaf

        withBoth statement =
            case statement of
                Emit values ->
                    Emit (inputs 0 before ++ values ++ inputs (before + kernel.inputWidth) after)

                _ ->
                    statement
    in
    { stage
        | kernel =
            { kernel
                | inputWidth = before + kernel.inputWidth + after
                , outputWidth = before + kernel.outputWidth + after
                , body = List.map withBoth (Ir.mapStatements (Ir.mapLeaves along) kernel.body)
            }
    }


given : List ScalarExpr -> Step -> Step
given args step =
    case step of
        Kernel stage ->
            Kernel { stage | args = List.map (List.map (substitute args)) stage.args }

        Barrier stage ->
            Barrier (givenStage args stage)


givenStage : List ScalarExpr -> Stage -> Stage
givenStage args stage =
    case stage of
        Named name own ->
            Named name (List.map (List.map (substitute args)) own)

        DupCat a b ->
            DupCat (List.map (givenStage args) a) (List.map (givenStage args) b)

        DupZip a b ->
            DupZip (List.map (givenStage args) a) (List.map (givenStage args) b)

        _ ->
            stage


substitute : List ScalarExpr -> ScalarExpr -> ScalarExpr
substitute args =
    Ir.mapLeaves
        (\leaf ->
            case leaf of
                Param index ->
                    Maybe.withDefault leaf (List.head (List.drop index args))

                _ ->
                    leaf
        )

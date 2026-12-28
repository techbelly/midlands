module Umgeni.Pass.Fuse exposing (fuse)

import Dict exposing (Dict)
import Umgeni.Ir as Ir exposing (FusedStage, Module, Pipeline, Process(..), Run(..), ScalarExpr(..), Stage(..))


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

        _ ->
            Just [ Barrier stage ]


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

module Umgeni.Pass.Fuse exposing (fuse)

{-| Fusion: a pipeline with nothing left to look up. The pipelines it names
are written out in place, and its kernels are gathered into runs. Within a
run a kernel hands each token straight to the next as so many numbers, with
no array made for it and no queue between them: that is where the time
goes, and a back end makes one piece of code of each run.

Two sorts in a row are one. `SortBy (@x) → SortBy (@y)` is two stable
sorts, which leave the stream ordered by (y, x); one sort by both keys,
the major first, gives the same order in one pass.

A pipeline is left as it was, which stays correct, if a stage of it is not
a kernel or a pipeline of this module, or if pipelines are nested more than
eight deep.

-}

import Dict exposing (Dict)
import Umgeni.Ir as Ir exposing (FusedStage, Module, Pipeline, Process(..), Run(..), ScalarExpr(..), Stage(..))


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


{-| A stage with its name looked up: a kernel, or a stage that needs the
whole stream.
-}
type Step
    = Kernel FusedStage
    | Barrier Stage


{-| The runs so far, latest first, and the next step: a kernel joins the
run of kernels before it, a sort joins the sort before it, and anything
else starts anew.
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


{-| The stages with every name looked up. A pipeline named is flattened in
its turn, and what it says of its own parameters is said of this one's: the
arguments it was given, put where it reads them.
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


{-| An expression over a pipeline's parameters, with what each was given.
-}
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

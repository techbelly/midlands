module Umgeni.ByKey exposing (ByKey, Taken(..), taken)

{-| Work a pipeline does group by group, which needs no sort.
-}

import Umgeni.Ir as Ir exposing (Access(..), FusedStage, Kernel, Run(..), ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Lists exposing (when)


{-| A GroupBy's keys, the kernels between, and the width and fields of the ReduceBy that ends them.
-}
type alias ByKey =
    { keys : List Int
    , stages : List FusedStage
    , width : Int
    , fields : List ( Int, ScalarExpr )
    }


{-| A pipeline's runs, as a back end with tables takes them.
-}
type Taken
    = AsItIs Run
    | Keyed ByKey


taken : List Run -> List Taken
taken runs =
    case runs of
        (Kernels before) :: (Whole (GroupBy keys stable)) :: rest ->
            case stretchFrom keys rest of
                Just ( stretch, after ) ->
                    let
                        ( left, withThoseBefore ) =
                            broughtIn before stretch
                    in
                    when (not (List.isEmpty left)) [ AsItIs (Kernels left) ] ++ (Keyed withThoseBefore :: taken after)

                Nothing ->
                    AsItIs (Kernels before) :: AsItIs (Whole (GroupBy keys stable)) :: taken rest

        (Whole (GroupBy keys stable)) :: rest ->
            case stretchFrom keys rest of
                Just ( stretch, after ) ->
                    Keyed stretch :: taken after

                Nothing ->
                    AsItIs (Whole (GroupBy keys stable)) :: taken rest

        run :: rest ->
            AsItIs run :: taken rest

        [] ->
            []


{-| The stretch a `GroupBy` by these keys starts, given the runs after it, and the runs left over.
-}
stretchFrom : List Int -> List Run -> Maybe ( ByKey, List Run )
stretchFrom keys after =
    let
        ifByKey reducedBy rest stretch =
            if keysAfter stretch.stages keys == Just reducedBy then
                Just ( stretch, rest )

            else
                Nothing
    in
    case after of
        (Whole (ReduceBy width reducedBy fields)) :: rest ->
            ifByKey reducedBy rest { keys = keys, stages = [], width = width, fields = fields }

        (Kernels stages) :: (Whole (ReduceBy width reducedBy fields)) :: rest ->
            ifByKey reducedBy rest { keys = keys, stages = stages, width = width, fields = fields }

        _ ->
            Nothing


{-| The kernels before the `GroupBy` left where they were, and the stretch with the rest in it.
-}
broughtIn : List FusedStage -> ByKey -> ( List FusedStage, ByKey )
broughtIn before stretch =
    case List.reverse before of
        nearest :: earlier ->
            case keysBefore nearest.kernel stretch.keys of
                Just keys ->
                    broughtIn (List.reverse earlier) { stretch | keys = keys, stages = nearest :: stretch.stages }

                Nothing ->
                    ( before, stretch )

        [] ->
            ( [], stretch )


keysBefore : Kernel -> List Int -> Maybe (List Int)
keysBefore kernel keys =
    let
        emitted statement =
            case statement of
                Emit values ->
                    Just values

                _ ->
                    Nothing

        emits =
            List.filterMap emitted (Ir.allStatements kernel.body)

        from slot values =
            case List.head (List.drop slot values) of
                Just (Input field) ->
                    Just field

                _ ->
                    Nothing

        cameFrom slot =
            case List.map (from slot) emits of
                (Just field) :: others ->
                    if List.all ((==) (Just field)) others then
                        Just field

                    else
                        Nothing

                _ ->
                    Nothing
    in
    if List.isEmpty kernel.stateInit && worksByKey kernel [] then
        List.foldr (\key found -> Maybe.map2 (::) (cameFrom key) found) (Just []) keys

    else
        Nothing


keysAfter : List FusedStage -> List Int -> Maybe (List Int)
keysAfter stages keys =
    List.foldl (\stage reached -> Maybe.andThen (handedOn stage.kernel) reached) (Just keys) stages


handedOn : Kernel -> List Int -> Maybe (List Int)
handedOn kernel keys =
    if worksByKey kernel keys then
        List.foldr (\key found -> Maybe.map2 (::) (Ir.carried kernel key) found) (Just []) keys

    else
        Nothing


worksByKey : Kernel -> List Int -> Bool
worksByKey kernel keys =
    let
        feeds statement =
            case statement of
                Feed _ ->
                    True

                TailFeed _ ->
                    True

                Forward _ ->
                    True

                _ ->
                    False
    in
    List.isEmpty kernel.prologue
        && List.isEmpty kernel.flush
        && not (List.any feeds (Ir.allStatements kernel.body))
        && keepsOnlyBy keys kernel


keepsOnlyBy : List Int -> Kernel -> Bool
keepsOnlyBy keys kernel =
    case ( kernel.stateInit, kernel.access ) of
        ( [], _ ) ->
            True

        ( state, Just (Scan scan) ) ->
            List.sort scan.keys == List.sort keys && List.length state == List.length scan.keys + 2

        _ ->
            False

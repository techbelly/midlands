module Umgeni.ByKey exposing (ByKey, Taken(..), taken)

{-| Work a pipeline does group by group, which needs no sort.

A `GroupBy` brings the tokens of each key together, and the way to do that
to a whole stream is to sort it. But where what follows works on each
group by itself, and ends by making each group one token, the groups need
never lie side by side. Each key can have a place of its own, and every
token be taken to its key's place as it comes. That is so of

    GroupBy (keys) → kernels → ReduceBy (keys; …)

when each kernel between the two keeps nothing from token to token, or
keeps only a running sum it has declared to be by those keys (`with … by`),
and hands the keys on as they came. Kernels just before the `GroupBy` that
keep nothing and hand the keys on are part of the stretch too.

The tokens of one key still meet in the order they arrived, and the groups
are given in the order of their keys, so every number comes out as the sort
would have left it. Only the sort is gone, and with it the need to hold
each token until the stream has ended.

A back end that can keep a table by key writes such a stretch as one piece
(Umgeni.Js does). One that cannot takes the runs as they are.

-}

import Umgeni.Ir as Ir exposing (Access(..), FusedStage, Kernel, Run(..), ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Lists exposing (when)


type alias ByKey =
    { keys : List Int -- where the key's fields are in the tokens that come, major first
    , stages : List FusedStage -- the kernels between, perhaps none
    , width : Int -- how wide the tokens the ReduceBy takes are
    , fields : List ( Int, ScalarExpr ) -- each slot the ReduceBy reduces, and the operator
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


{-| The stretch that starts at a `GroupBy` by these keys, given what comes
after the `GroupBy`, and the runs after the stretch: if the key that
reaches the `ReduceBy` is the one it reduces by.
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


{-| The kernels just before the `GroupBy` that may be part of the stretch
too, taken into it, and those that are left where they were.

A kernel that keeps nothing, and gives each token it makes the key of the
token it was made from, does the same to a stream before it is sorted as
after: sorting keeps the order of tokens of one key. So the `GroupBy` could
as well stand before such a kernel, by the fields the key came from, and
the kernel's tokens go to their cells without ever being a stream.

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


{-| Where the key's fields were in the token a kernel was given, if it
keeps nothing and every token it makes has them from there.
-}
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


{-| Where the key's fields are after the kernels, if every kernel works key
by key and hands them on.
-}
keysAfter : List FusedStage -> List Int -> Maybe (List Int)
keysAfter stages keys =
    List.foldl (\stage reached -> Maybe.andThen (handedOn stage.kernel) reached) (Just keys) stages


handedOn : Kernel -> List Int -> Maybe (List Int)
handedOn kernel keys =
    if worksByKey kernel keys then
        List.foldr (\key found -> Maybe.map2 (::) (Ir.carried kernel key) found) (Just []) keys

    else
        Nothing


{-| A kernel that does the same for a token whatever tokens of other keys
came before it: it has nothing to do before the first token or after the
last, it does not feed itself, and it keeps nothing, or only by the key.
-}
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


{-| Whether all a kernel keeps is a running sum by these keys. sugar.mooi
writes such a sum as state: the sum, the last token's key field by field,
and whether a token has come. A kernel with more state than that keeps
something of its own as well, which is not by the key.
-}
keepsOnlyBy : List Int -> Kernel -> Bool
keepsOnlyBy keys kernel =
    case ( kernel.stateInit, kernel.access ) of
        ( [], _ ) ->
            True

        ( state, Just (Scan scan) ) ->
            List.sort scan.keys == List.sort keys && List.length state == List.length scan.keys + 2

        _ ->
            False

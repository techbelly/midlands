module Umgeni.Pass.Prune exposing (prune)

{-| Pruning: a `let` that nothing reads or assigns is dropped. A field
taken out of a record and never used; a shared value whose readers were
themselves dropped. Expressions do nothing but answer, so nothing is lost.

It runs after sharing, and again until nothing goes, since a dead `let` may
have been the last reader of another.

-}

import Dict
import Set exposing (Set)
import Umgeni.Ir as Ir exposing (Module, Stmt(..))


prune : Module -> Module
prune =
    Ir.mapKernels (Ir.mapRegions pruneRegion)


{-| A region is one scope and binds a name once, so what is read or
assigned is counted over the whole of it.
-}
pruneRegion : List Stmt -> List Stmt
pruneRegion stmts =
    let
        assigned =
            List.filterMap
                (\stmt ->
                    case stmt of
                        Assign name _ ->
                            Just name

                        _ ->
                            Nothing
                )
                (Ir.allStmts stmts)

        live =
            Set.union (Set.fromList (Dict.keys (Ir.localReads stmts))) (Set.fromList assigned)

        kept =
            keep live stmts
    in
    if List.length (Ir.allStmts kept) == List.length (Ir.allStmts stmts) then
        stmts

    else
        pruneRegion kept


keep : Set String -> List Stmt -> List Stmt
keep live stmts =
    List.filterMap
        (\stmt ->
            case stmt of
                Let name _ ->
                    if Set.member name live then
                        Just stmt

                    else
                        Nothing

                If cond then_ else_ ->
                    Just (If cond (keep live then_) (keep live else_))

                _ ->
                    Just stmt
        )
        stmts

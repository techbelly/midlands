module Umgeni.Pass.Prune exposing (prune)

import Dict
import Set exposing (Set)
import Umgeni.Ir as Ir exposing (Module, Statement(..))


{-| Drops each `let` that nothing reads or assigns, until nothing more goes.
-}
prune : Module -> Module
prune =
    Ir.mapKernels (Ir.mapRegions pruneRegion)


pruneRegion : List Statement -> List Statement
pruneRegion statements =
    let
        assigned =
            List.filterMap
                (\statement ->
                    case statement of
                        Assign name _ ->
                            Just name

                        _ ->
                            Nothing
                )
                (Ir.allStatements statements)

        live =
            Set.union (Set.fromList (Dict.keys (Ir.localReads statements))) (Set.fromList assigned)

        kept =
            keep live statements
    in
    if List.length (Ir.allStatements kept) == List.length (Ir.allStatements statements) then
        statements

    else
        pruneRegion kept


keep : Set String -> List Statement -> List Statement
keep live statements =
    List.filterMap
        (\statement ->
            case statement of
                Let name _ ->
                    if Set.member name live then
                        Just statement

                    else
                        Nothing

                If cond then_ else_ ->
                    Just (If cond (keep live then_) (keep live else_))

                _ ->
                    Just statement
        )
        statements

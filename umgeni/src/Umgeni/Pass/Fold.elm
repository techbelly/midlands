module Umgeni.Pass.Fold exposing (fold)

import Umgeni.Ir as Ir exposing (Module, ScalarExpr(..))
import Umgeni.Scalar as Scalar


{-| An operation on constants becomes the constant, where that is finite.
-}
fold : Module -> Module
fold =
    Ir.mapKernels
        (\kernel ->
            Ir.mapRegions (Ir.mapStatements foldExpr) { kernel | stateInit = List.map foldExpr kernel.stateInit }
        )


foldExpr : ScalarExpr -> ScalarExpr
foldExpr expression =
    let
        folded =
            Ir.mapOperands foldExpr expression
    in
    case folded of
        Bin op (Const a) (Const b) ->
            finite ((Scalar.binary op).apply a b) |> Maybe.withDefault folded

        Un op (Const a) ->
            finite ((Scalar.unary op).apply a) |> Maybe.withDefault folded

        Select (Const cond) then_ else_ ->
            if cond /= 0 then
                then_

            else
                else_

        _ ->
            folded


finite : Float -> Maybe ScalarExpr
finite value =
    if isNaN value || isInfinite value then
        Nothing

    else
        Just (Const value)

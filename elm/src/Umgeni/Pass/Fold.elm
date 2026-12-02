module Umgeni.Pass.Fold exposing (fold, foldExpr)

{-| Folding: an operation on constants is the constant. A Bézier's midpoint
divides by `1 / 2`; a guard on a literal is one of its branches.

It runs before sharing, so that what is shared is what is left, and it
works a constant out with the functions the interpreter uses
(Umgeni.Scalar), so compiled code and interpreted agree to the last bit. A
result that is not finite is left as written: the back ends spell NaN and
infinity differently, or not at all.

-}

import Umgeni.Ir as Ir exposing (Module, ScalarExpr(..))
import Umgeni.Scalar as Scalar


fold : Module -> Module
fold =
    Ir.mapKernels
        (\k ->
            Ir.mapRegions (Ir.mapStmts foldExpr) { k | stateInit = List.map foldExpr k.stateInit }
        )


foldExpr : ScalarExpr -> ScalarExpr
foldExpr e =
    let
        folded =
            Ir.mapOperands foldExpr e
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

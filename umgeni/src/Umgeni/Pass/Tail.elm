module Umgeni.Pass.Tail exposing (Looping(..), looping, tail)

import Umgeni.Ir as Ir exposing (Module, Statement(..))


{-| Marks as a tail feed each `<<` in a kernel's body that is the last thing its token does.
-}
tail : Module -> Module
tail =
    Ir.mapKernels (\kernel -> { kernel | body = mark kernel.body })


mark : List Statement -> List Statement
mark statements =
    case List.reverse statements of
        (Feed values) :: before ->
            List.reverse (TailFeed values :: before)

        (If cond then_ else_) :: before ->
            List.reverse (If cond (mark then_) (mark else_) :: before)

        _ ->
            statements


{-| How a body runs: straight if it never feeds, a loop if every feed is a tail feed, else from a list.
-}
type Looping
    = Straight
    | Loop
    | Worklist


looping : List Statement -> Looping
looping body =
    let
        all =
            Ir.allStatements body

        waits statement =
            case statement of
                Feed _ ->
                    True

                _ ->
                    False

        turns statement =
            case statement of
                TailFeed _ ->
                    True

                _ ->
                    False
    in
    if List.any waits all then
        Worklist

    else if List.any turns all then
        Loop

    else
        Straight

module Umgeni.Pass.Tail exposing (Looping(..), looping, tail)

{-| Tail feeds: a `<<` that is the last thing its token does.

What a kernel feeds back waits on a list, last in first out. A feed that
nothing follows would be put on the list and taken straight off: it is
simply the next token. This pass marks such feeds, and a back end goes
round its loop again for one. A kernel whose every feed is a tail feed
(ExpandSpans: `>> …; << …`) needs no list at all. DecomposeBeziers feeds
twice in a row: its first feed waits and its second is the next turn.

Only the body is marked. A prologue's feeds come before there is a loop.

-}

import Umgeni.Ir as Ir exposing (Module, Statement(..))


tail : Module -> Module
tail =
    Ir.mapKernels (\kernel -> { kernel | body = mark kernel.body })


{-| The last statement of a block is in tail position, and so is the last
of each branch of an `if` that is.
-}
mark : List Statement -> List Statement
mark statements =
    case List.reverse statements of
        (Feed values) :: before ->
            List.reverse (TailFeed values :: before)

        (If cond then_ else_) :: before ->
            List.reverse (If cond (mark then_) (mark else_) :: before)

        _ ->
            statements


{-| How a back end runs a body: straight through if it never feeds; as a
loop over one token if every feed is a tail feed; and otherwise from a
list of the tokens waiting.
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

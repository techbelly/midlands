module Umgeni.Lists exposing (Position, lines, mapThrough, mapWithPosition, when)

{-| What several of the passes and back ends each want of a list, said
once.
-}


{-| Items that are there only on a condition.
-}
when : Bool -> List a -> List a
when condition items =
    if condition then
        items

    else
        []


{-| Lines joined, with nothing for a line that is empty.
-}
lines : List String -> String
lines all =
    String.join "\n" (List.filter (\line -> line /= "") all)


{-| Each item made into something in order, each taking what the one
before left: numbers not yet given out, names not yet used.
-}
mapThrough : (a -> state -> ( b, state )) -> List a -> state -> ( List b, state )
mapThrough step items start =
    List.foldl
        (\item ( done, state ) ->
            let
                ( made, next ) =
                    step item state
            in
            ( made :: done, next )
        )
        ( [], start )
        items
        |> Tuple.mapFirst List.reverse


{-| Where an item is in its list: its number, from 0, and whether it is
the last.
-}
type alias Position =
    { number : Int
    , isLast : Bool
    }


{-| Each item made into something, given where it is in the list.
-}
mapWithPosition : (Position -> a -> b) -> List a -> List b
mapWithPosition make items =
    let
        last =
            List.length items - 1
    in
    List.indexedMap (\number item -> make { number = number, isLast = number == last } item) items

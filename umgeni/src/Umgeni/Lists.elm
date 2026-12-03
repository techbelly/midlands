module Umgeni.Lists exposing (each, lines, mapThrough, when)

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


{-| Each item's result in order, or the first reason there is none.
-}
each : (a -> Result error b) -> List a -> Result error (List b)
each attempt items =
    List.foldr (\item rest -> Result.map2 (::) (attempt item) rest) (Ok []) items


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

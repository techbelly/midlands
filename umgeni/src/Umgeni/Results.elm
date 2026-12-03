module Umgeni.Results exposing (all, fold)

{-| Things that can each fail, done to a whole list.
-}


{-| Every element in turn; the first that fails is the failure of them all.
-}
all : (a -> Result e b) -> List a -> Result e (List b)
all f list =
    List.foldr (\x rest -> Result.map2 (::) (f x) rest) (Ok []) list


{-| A fold whose every step can fail; the first that does ends it.
-}
fold : (a -> b -> Result e b) -> b -> List a -> Result e b
fold step start list =
    List.foldl (\x so -> Result.andThen (step x) so) (Ok start) list

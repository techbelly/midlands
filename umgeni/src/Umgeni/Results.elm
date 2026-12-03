module Umgeni.Results exposing (fold, traverse)

{-| Things that can each fail, done to a whole list.
-}


{-| What each element comes to, in order; the first that fails is the
failure of them all.
-}
traverse : (a -> Result e b) -> List a -> Result e (List b)
traverse attempt list =
    List.foldr (\item rest -> Result.map2 (::) (attempt item) rest) (Ok []) list


{-| A fold whose every step can fail; the first that does ends it.
-}
fold : (a -> b -> Result e b) -> b -> List a -> Result e b
fold step start list =
    List.foldl (\item soFar -> Result.andThen (step item) soFar) (Ok start) list

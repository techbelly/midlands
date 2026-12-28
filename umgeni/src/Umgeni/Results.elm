module Umgeni.Results exposing (fold, traverse)


traverse : (a -> Result e b) -> List a -> Result e (List b)
traverse attempt list =
    List.foldr (\item rest -> Result.map2 (::) (attempt item) rest) (Ok []) list


fold : (a -> b -> Result e b) -> b -> List a -> Result e b
fold step start list =
    List.foldl (\item soFar -> Result.andThen (step item) soFar) (Ok start) list

module Nile.Decode exposing (type_)

{-| A type of the syntax tree read back from plain data: the equations hand
the host the tree's types as they found them.
-}

import Dict
import Mooi exposing (Value(..))
import Nile.Ast as A


type_ : Value s -> Maybe A.Type
type_ v =
    case v of
        Rec has ->
            case ( Dict.get "kind" has, Dict.get "name" has, Dict.get "elements" has ) of
                ( Just (Str "namedType"), Just (Str name), _ ) ->
                    Just (A.NamedType name)

                ( Just (Str "tupleType"), _, Just (List elements) ) ->
                    Maybe.map A.TupleType (traverse type_ elements)

                ( Just (Str "recordType"), _, _ ) ->
                    case Dict.get "fields" has of
                        Just (List groups) ->
                            Maybe.map A.RecordType (traverse param groups)

                        _ ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


param : Value s -> Maybe A.Param
param v =
    case v of
        Rec has ->
            case ( Dict.get "names" has, Dict.get "type" has ) of
                ( Just (List names), Just t ) ->
                    Maybe.map2 A.Param (traverse text names) (type_ t)

                _ ->
                    Nothing

        _ ->
            Nothing


text : Value s -> Maybe String
text v =
    case v of
        Str s ->
            Just s

        _ ->
            Nothing


{-| What each element reads as, or nothing if any of them does not.
-}
traverse : (a -> Maybe b) -> List a -> Maybe (List b)
traverse f xs =
    List.foldr (\x rest -> Maybe.map2 (::) (f x) rest) (Just []) xs

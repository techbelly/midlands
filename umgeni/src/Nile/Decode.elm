module Nile.Decode exposing (type_)

{-| A type of the syntax tree read back from plain data: the equations hand
the host the tree's types as they found them.
-}

import Mooi exposing (Value(..))
import Mooi.Data as Data exposing (field)
import Nile.Ast as A


type_ : Value s -> Maybe A.Type
type_ value =
    case field "kind" value of
        Str "namedType" ->
            Maybe.map A.NamedType (Data.string (field "name" value))

        Str "tupleType" ->
            Maybe.map A.TupleType (Data.listOf type_ (field "elements" value))

        Str "recordType" ->
            Maybe.map A.RecordType (Data.listOf param (field "fields" value))

        _ ->
            Nothing


param : Value s -> Maybe A.Param
param value =
    Maybe.map2 A.Param
        (Data.listOf Data.string (field "names" value))
        (type_ (field "type" value))

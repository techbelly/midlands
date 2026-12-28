module Mooi.Data exposing
    ( field
    , items
    , listOf
    , node
    , number
    , record
    , string
    , text
    )

import Dict
import Mooi exposing (Value(..))


record : List ( String, Value s ) -> Value s
record fields =
    Rec (Dict.fromList fields)


node : String -> List ( String, Value s ) -> Value s
node kind fields =
    record (( "kind", Str kind ) :: fields)


{-| A record's field, or the missing value if it has none (or is no record).
-}
field : String -> Value s -> Value s
field name value =
    case value of
        Rec fields ->
            Maybe.withDefault Null (Dict.get name fields)

        _ ->
            Null


{-| A value written as text, whatever it is; `string` answers only if it is one.
-}
text : Value s -> String
text value =
    case value of
        Str written ->
            written

        _ ->
            Mooi.toStr value


string : Value s -> Maybe String
string value =
    case value of
        Str written ->
            Just written

        _ ->
            Nothing


number : Value s -> Maybe Float
number value =
    case value of
        Num float ->
            Just float

        _ ->
            Nothing


items : Value s -> Maybe (List (Value s))
items value =
    case value of
        List values ->
            Just values

        _ ->
            Nothing


{-| A list with each of its items read, or nothing if it is no list or any item does not read.
-}
listOf : (Value s -> Maybe a) -> Value s -> Maybe (List a)
listOf item value =
    items value
        |> Maybe.andThen (List.foldr (\each rest -> Maybe.map2 (::) (item each) rest) (Just []))

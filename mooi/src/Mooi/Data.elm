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

{-| mooi's plain data, made and taken apart.

The equations are mooi, so whatever is handed to them, and whatever they
hand back, is mooi's data (`Mooi.Value`): a record, a list, a string, a
number. These are the few ways of making and reading it that the modules
around the equations share. Each of those modules turns what it is handed
into types of its own as soon as it has it.

There are two ways to read. `field` and `text` always answer: a field that
is not there is the missing value, and anything can be written as text.
`string`, `number`, `items` and `listOf` answer only if the value is what
they were asked for, and whoever asked says what the mistake is if it is
not.

-}

import Dict
import Mooi exposing (Value(..))


record : List ( String, Value s ) -> Value s
record fields =
    Rec (Dict.fromList fields)


{-| A record that says what kind of thing it is: the equations tell
`bin{…}` from `emit{…}` by it.
-}
node : String -> List ( String, Value s ) -> Value s
node kind fields =
    record (( "kind", Str kind ) :: fields)



-- READING, WHATEVER IS THERE


{-| A record's field, or the missing value if it has none (or is no record).
-}
field : String -> Value s -> Value s
field name value =
    case value of
        Rec fields ->
            Maybe.withDefault Null (Dict.get name fields)

        _ ->
            Null


{-| A name, as the equations pass one.
-}
text : Value s -> String
text value =
    case value of
        Str written ->
            written

        _ ->
            Mooi.toStr value



-- READING, IF IT IS WHAT WAS ASKED FOR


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


{-| A list with each of its items read, or nothing if it is no list or any
item does not read.
-}
listOf : (Value s -> Maybe a) -> Value s -> Maybe (List a)
listOf item value =
    items value
        |> Maybe.andThen (List.foldr (\each rest -> Maybe.map2 (::) (item each) rest) (Just []))

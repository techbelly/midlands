module Umgeni.Data exposing (field, node, record, text)

{-| mooi's plain data, made and taken apart.

The equations are mooi, so whatever is handed to them, and whatever they
hand back, is mooi's data (`Mooi.Value`): a record, a list, a string, a
number. These are the few ways of making and reading it that the modules
around the equations share. Each of those modules turns what it is handed
into types of its own as soon as it has it.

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
        Str string ->
            string

        _ ->
            Mooi.toStr value

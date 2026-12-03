module Umgeni.Shape exposing
    ( Field
    , ParamGroup
    , Shape(..)
    , Stream
    , decode
    , encode
    , fieldInfo
    , fromScalars
    , fromSlots
    , paramEnv
    , paramWidth
    , realField
    , tokenLayout
    , width
    )

{-| Shapes: a Nile value under elaboration is a tree with a scalar at each
leaf and a record (or tuple) at each node, and its shape is the tree's
skeleton. The algebra over those trees (fitting, broadcasting, lifting,
destructuring) is written in values.mooi. What is here is what a host must
build before the equations run: shapes from types, a record's layout for
whoever makes tokens of it, and values that read consecutive slots.
-}

import Mooi exposing (Value(..))
import Mooi.Data as Data exposing (node, record)


type Shape
    = Real
    | Record (Maybe String) (List Field) -- its name (none: a tuple) and fields


type alias Field =
    { name : Maybe String
    , shape : Shape
    }


{-| A process's stream types: what comes in, what goes out.
-}
type alias Stream =
    { input : Shape
    , output : Shape
    }


{-| Parameters that share a shape, in declaration order.
-}
type alias ParamGroup =
    { names : List String
    , shape : Shape
    }


width : Shape -> Int
width shape =
    case shape of
        Real ->
            1

        Record _ fields ->
            List.sum (List.map (\field -> width field.shape) fields)


{-| Where each of some shapes starts when they lie one after another from
a base: the first at the base, the next after the first's leaves, and so on.
-}
starts : Int -> List Shape -> List Int
starts base shapes =
    case shapes of
        [] ->
            []

        first :: rest ->
            base :: starts (base + width first) rest



-- AS THE EQUATIONS SEE THEM


encode : Shape -> Value s
encode shape =
    case shape of
        Real ->
            node "real" []

        Record name fields ->
            node "record"
                [ ( "name", optional name )
                , ( "fields", List (List.map encodeField fields) )
                ]


encodeField : Field -> Value s
encodeField field =
    record [ ( "name", optional field.name ), ( "shape", encode field.shape ) ]


optional : Maybe String -> Value s
optional name =
    Maybe.withDefault Null (Maybe.map Str name)


decode : Value s -> Maybe Shape
decode value =
    case Data.field "kind" value of
        Str "real" ->
            Just Real

        Str "record" ->
            Data.listOf decodeField (Data.field "fields" value)
                |> Maybe.map (Record (Data.string (Data.field "name" value)))

        _ ->
            Nothing


decodeField : Value s -> Maybe Field
decodeField value =
    decode (Data.field "shape" value)
        |> Maybe.map (Field (Data.string (Data.field "name" value)))



-- LAYOUTS


{-| A record's named fields as a token holds them: each by its path (dotted
for a field of a nested record), with where it starts and how wide it is.
-}
tokenLayout : Shape -> List { path : String, at : Int, width : Int }
tokenLayout shape =
    layoutFrom "" 0 shape


layoutFrom : String -> Int -> Shape -> List { path : String, at : Int, width : Int }
layoutFrom prefix base shape =
    case shape of
        Real ->
            []

        Record _ fields ->
            List.concat (List.map2 (fieldLayout prefix) fields (starts base (List.map .shape fields)))


{-| A named field, and after it the named fields inside it. A field with
no name (a tuple's) is not in the layout, and nor is anything inside it.
-}
fieldLayout : String -> Field -> Int -> List { path : String, at : Int, width : Int }
fieldLayout prefix field at =
    case field.name of
        Just name ->
            { path = prefix ++ name, at = at, width = width field.shape }
                :: layoutFrom (prefix ++ name ++ ".") at field.shape

        Nothing ->
            []


{-| Where a named field is among a shape's leaves, and its shape.
-}
fieldInfo : Shape -> String -> Result String { offset : Int, shape : Shape }
fieldInfo shape name =
    case shape of
        Real ->
            Err ("a Real has no field '." ++ name ++ "'")

        Record recordName fields ->
            let
                find at remaining =
                    case remaining of
                        [] ->
                            Err ("type '" ++ Maybe.withDefault "(tuple)" recordName ++ "' has no field '." ++ name ++ "'")

                        field :: others ->
                            if field.name == Just name then
                                Ok { offset = at, shape = field.shape }

                            else
                                find (at + width field.shape) others
            in
            find 0 fields


{-| The offset of a field that must be a Real (a sort or group key, a
reduced field): `what` names the use, for the complaint.
-}
realField : Shape -> String -> String -> Result String Int
realField shape name what =
    fieldInfo shape name
        |> Result.andThen
            (\found ->
                if found.shape == Real then
                    Ok found.offset

                else
                    Err (what ++ " '@" ++ name ++ "' must be a Real field")
            )



-- VALUES THAT READ SLOTS


{-| The value of a shape that reads consecutive slots of one kind (param,
state, input) from a base.
-}
fromSlots : Shape -> String -> Int -> Value s
fromSlots shape kind base =
    case shape of
        Real ->
            scalar (node kind [ ( "index", Num (toFloat base) ) ])

        Record _ fields ->
            aggregate shape
                (List.map2 (\field at -> fromSlots field.shape kind at)
                    fields
                    (starts base (List.map .shape fields))
                )


{-| The value of a shape whose leaves are these scalars, in order: a token,
or a parameter, as the equations take one.
-}
fromScalars : Shape -> List (Value s) -> Value s
fromScalars shape scalars =
    case shape of
        Real ->
            scalar (Maybe.withDefault Null (List.head scalars))

        Record _ fields ->
            aggregate shape
                (List.map2 (\field at -> fromScalars field.shape (List.drop at scalars))
                    fields
                    (starts 0 (List.map .shape fields))
                )


{-| A value at a leaf, as values.mooi holds one.
-}
scalar : Value s -> Value s
scalar expr =
    node "scalar" [ ( "expr", expr ) ]


{-| A record's value, as values.mooi holds one: its shape and its fields'
values, in order.
-}
aggregate : Shape -> List (Value s) -> Value s
aggregate shape parts =
    node "agg" [ ( "shape", encode shape ), ( "parts", List parts ) ]


paramWidth : List ParamGroup -> Int
paramWidth groups =
    List.sum (List.map (\group -> List.length group.names * width group.shape) groups)


{-| The parameters as names and values, each over its own slots: `part`
makes the value of a shape that starts at a slot.
-}
paramEnv : List ParamGroup -> (Shape -> Int -> Value s) -> List ( String, Value s )
paramEnv groups part =
    let
        params =
            List.concatMap (\group -> List.map (\name -> { name = name, shape = group.shape }) group.names) groups
    in
    List.map2 (\param at -> ( param.name, part param.shape at ))
        params
        (starts 0 (List.map .shape params))

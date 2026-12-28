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

import Mooi exposing (Value(..))
import Mooi.Data as Data exposing (node, record)


{-| A Nile value's skeleton: Real at a leaf, or a Record with its name (none: a tuple) and fields.
-}
type Shape
    = Real
    | Record (Maybe String) (List Field)


type alias Field =
    { name : Maybe String
    , shape : Shape
    }


type alias Stream =
    { input : Shape
    , output : Shape
    }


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


{-| Where each of some shapes starts when they lie one after another from a base.
-}
starts : Int -> List Shape -> List Int
starts base shapes =
    case shapes of
        [] ->
            []

        first :: rest ->
            base :: starts (base + width first) rest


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


{-| A record's named fields as a token holds them, each by its path (dotted when nested).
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


fieldLayout : String -> Field -> Int -> List { path : String, at : Int, width : Int }
fieldLayout prefix field at =
    case field.name of
        Just name ->
            { path = prefix ++ name, at = at, width = width field.shape }
                :: layoutFrom (prefix ++ name ++ ".") at field.shape

        Nothing ->
            []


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


{-| The offset of a field that must be a Real; `what` names the use, for the complaint.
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


{-| The value of a shape that reads consecutive slots of one kind (param, state, input) from a base.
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


scalar : Value s -> Value s
scalar expr =
    node "scalar" [ ( "expr", expr ) ]


aggregate : Shape -> List (Value s) -> Value s
aggregate shape parts =
    node "agg" [ ( "shape", encode shape ), ( "parts", List parts ) ]


paramWidth : List ParamGroup -> Int
paramWidth groups =
    List.sum (List.map (\group -> List.length group.names * width group.shape) groups)


{-| The parameters as names and values; `part` makes the value of a shape that starts at a slot.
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

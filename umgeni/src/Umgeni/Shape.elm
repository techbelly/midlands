module Umgeni.Shape exposing (Field, ParamGroup, Shape(..), Stream, decode, encode, fieldInfo, fromScalars, fromSlots, paramEnv, paramWidth, realField, tokenLayout, width)

{-| Shapes: a Nile value under elaboration is a tree with a scalar at each
leaf and a record (or tuple) at each node, and its shape is the tree's
skeleton. The algebra over those trees (fitting, broadcasting, lifting,
destructuring) is written in values.mooi. What is here is what a host must
build before the equations run: shapes from types, a record's layout for
whoever makes tokens of it, and values that read consecutive slots.
-}

import Dict
import Mooi exposing (Value(..))
import Umgeni.Data exposing (node, record)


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
            List.sum (List.map (\f -> width f.shape) fields)



-- AS THE EQUATIONS SEE THEM


encode : Shape -> Value s
encode shape =
    case shape of
        Real ->
            node "real" []

        Record name fields ->
            node "record"
                [ ( "name", optional name )
                , ( "fields", List (List.map (\f -> record [ ( "name", optional f.name ), ( "shape", encode f.shape ) ]) fields) )
                ]


optional : Maybe String -> Value s
optional name =
    Maybe.withDefault Null (Maybe.map Str name)


decode : Value s -> Maybe Shape
decode v =
    case v of
        Rec has ->
            case Dict.get "kind" has of
                Just (Str "real") ->
                    Just Real

                Just (Str "record") ->
                    case Dict.get "fields" has of
                        Just (List fields) ->
                            List.foldr (\f rest -> Maybe.map2 (::) (decodeField f) rest) (Just []) fields
                                |> Maybe.map (Record (nameOf (Dict.get "name" has)))

                        _ ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


nameOf : Maybe (Value s) -> Maybe String
nameOf v =
    case v of
        Just (Str n) ->
            Just n

        _ ->
            Nothing


decodeField : Value s -> Maybe Field
decodeField v =
    case v of
        Rec has ->
            Dict.get "shape" has |> Maybe.andThen decode |> Maybe.map (Field (nameOf (Dict.get "name" has)))

        _ ->
            Nothing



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
            List.foldl
                (\f ( at, found ) ->
                    case f.name of
                        Just n ->
                            ( at + width f.shape, found ++ ({ path = prefix ++ n, at = at, width = width f.shape } :: layoutFrom (prefix ++ n ++ ".") at f.shape) )

                        Nothing ->
                            ( at + width f.shape, found )
                )
                ( base, [] )
                fields
                |> Tuple.second


{-| Where a named field is among a shape's leaves, and its shape.
-}
fieldInfo : Shape -> String -> Result String { offset : Int, shape : Shape }
fieldInfo shape field =
    case shape of
        Real ->
            Err ("a Real has no field '." ++ field ++ "'")

        Record recordName fields ->
            let
                find at rest =
                    case rest of
                        [] ->
                            Err ("type '" ++ Maybe.withDefault "(tuple)" recordName ++ "' has no field '." ++ field ++ "'")

                        f :: more ->
                            if f.name == Just field then
                                Ok { offset = at, shape = f.shape }

                            else
                                find (at + width f.shape) more
            in
            find 0 fields


{-| The offset of a field that must be a Real (a sort or group key, a
reduced field): `what` names the use, for the complaint.
-}
realField : Shape -> String -> String -> Result String Int
realField shape field what =
    fieldInfo shape field
        |> Result.andThen
            (\found ->
                if found.shape == Real then
                    Ok found.offset

                else
                    Err (what ++ " '@" ++ field ++ "' must be a Real field")
            )



-- VALUES THAT READ SLOTS


{-| The value of a shape that reads consecutive slots of one kind (param,
state, input) from a base.
-}
fromSlots : Shape -> String -> Int -> Value s
fromSlots shape kind base =
    case shape of
        Real ->
            node "scalar" [ ( "expr", node kind [ ( "index", Num (toFloat base) ) ] ) ]

        Record _ fields ->
            node "agg"
                [ ( "shape", encode shape )
                , ( "parts"
                  , List
                        (List.foldl (\f ( at, parts ) -> ( at + width f.shape, fromSlots f.shape kind at :: parts )) ( base, [] ) fields
                            |> Tuple.second
                            |> List.reverse
                        )
                  )
                ]


{-| The value of a shape whose leaves are these scalars, in order: a token,
or a parameter, as the equations take one.
-}
fromScalars : Shape -> List (Value s) -> Value s
fromScalars shape scalars =
    case shape of
        Real ->
            node "scalar" [ ( "expr", Maybe.withDefault Null (List.head scalars) ) ]

        Record _ fields ->
            node "agg"
                [ ( "shape", encode shape )
                , ( "parts"
                  , List
                        (List.foldl (\f ( rest, parts ) -> ( List.drop (width f.shape) rest, fromScalars f.shape rest :: parts )) ( scalars, [] ) fields
                            |> Tuple.second
                            |> List.reverse
                        )
                  )
                ]


paramWidth : List ParamGroup -> Int
paramWidth groups =
    List.sum (List.map (\g -> List.length g.names * width g.shape) groups)


{-| The parameters as names and values, each over its own slots: `part`
makes the value of a shape that starts at a slot.
-}
paramEnv : List ParamGroup -> (Shape -> Int -> Value s) -> List ( String, Value s )
paramEnv groups part =
    List.foldl
        (\g so -> List.foldl (\n ( env, at ) -> ( ( n, part g.shape at ) :: env, at + width g.shape )) so g.names)
        ( [], 0 )
        groups
        |> Tuple.first
        |> List.reverse

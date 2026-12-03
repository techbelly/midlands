module Mooi.Json exposing (decoder, encode)

{-| mooi's values to and from JSON: everything but a function has a JSON of
its own. (A function is written as the text "<function>".)
-}

import Dict
import Json.Decode as D
import Json.Encode as E
import Mooi exposing (Value(..))


encode : Value s -> E.Value
encode value =
    case value of
        Null ->
            E.null

        Bool truth ->
            E.bool truth

        Num number ->
            E.float number

        Str text ->
            E.string text

        List items ->
            E.list encode items

        Rec fields ->
            E.object (List.map (Tuple.mapSecond encode) (Dict.toList fields))

        Fn _ ->
            E.string "<function>"


decoder : D.Decoder (Value s)
decoder =
    D.oneOf
        [ D.null Null
        , D.map Bool D.bool
        , D.map Num D.float
        , D.map Str D.string
        , D.map List (D.list (D.lazy (\_ -> decoder)))
        , D.map Rec (D.dict (D.lazy (\_ -> decoder)))
        ]

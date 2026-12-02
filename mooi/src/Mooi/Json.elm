module Mooi.Json exposing (decoder, encode)

{-| mooi's values to and from JSON: everything but a function has a JSON of
its own. (A function is written as the text "<function>".)
-}

import Dict
import Json.Decode as D
import Json.Encode as E
import Mooi exposing (Value(..))


encode : Value s -> E.Value
encode v =
    case v of
        Null ->
            E.null

        Bool b ->
            E.bool b

        Num n ->
            E.float n

        Str s ->
            E.string s

        List xs ->
            E.list encode xs

        Rec fields ->
            E.object (List.map (\( k, x ) -> ( k, encode x )) (Dict.toList fields))

        Fn _ _ _ ->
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

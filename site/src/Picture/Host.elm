module Picture.Host exposing (Answer(..), Box, Painted, Place, Whole, answer, fontAsked, key, layerAsked, streamAsked, wholeKey)

{-| What the picture's figure asks its host and what the host answers
(site/host.js says what it does for each).

A figure asks through one port and is answered through another, and an
answer carries only the id of what was asked. So what was asked is a type
here, and its id is made and read back in one place.

-}

import Json.Decode as D
import Json.Encode as E
import Picture.Painting as Painting exposing (Extent, Font, Glyph, Painting, Token)


{-| What can be asked for: the letters of a layer's text; a layer painted,
in one painting of the whole picture or another; a stream of the layer
being looked at.
-}
type Asked
    = FontFor Int
    | LayerPainted Int Int
    | StreamAt Place


{-| A stream: the one after so many stages of one of a layer's paintings.
-}
type alias Place =
    { painting : Int
    , after : Int
    }


type Answer
    = FontRead Int (Result String Font)
    | LayerDone { layer : Int, round : Int } (Result String Painted)
    | StreamRead Place (Result String (List Token))


{-| What the host says of a layer it has painted: the box its pixels are
in, and for each painting how many tokens there were before the first
stage and after each one. With the last layer of a round it says what the
whole picture came to as well.
-}
type alias Painted =
    { box : Box
    , counts : List (List Int)
    , ms : Float
    , whole : Maybe Whole
    }


{-| The whole picture, mixed from its layers' pixels as they were painted:
its box, and how many pixels it has.
-}
type alias Whole =
    { box : Box
    , pixels : Int
    }


type alias Box =
    { left : Float
    , top : Float
    , width : Float
    , height : Float
    }



-- ASKING


fontAsked : Int -> { file : String, text : String } -> E.Value
fontAsked layer { file, text } =
    asked "glyphs" (FontFor layer) [ ( "font", E.string file ), ( "text", E.string text ) ]


{-| A layer's pixels are what its paintings' pixels are mixed to. The host
keeps them under the layer's key, and a `<nile-layer>` with that key shows
them.

The layer's pixels go into the whole picture too, which the host mixes
from each layer's as it paints them and keeps under `wholeKey`. For that
the layers of a round are asked for front first, and `last` says which is
the one at the back.

-}
layerAsked : { layer : Int, round : Int, last : Bool } -> String -> Extent -> List Painting -> E.Value
layerAsked { layer, round, last } source extent paintings =
    asked "paint"
        (LayerPainted layer round)
        [ ( "source", E.string source )
        , ( "key", E.string (key layer) )
        , ( "paints", E.list (paint extent) paintings )
        , ( "mix", Painting.mixing )
        , ( "into", E.object [ ( "key", E.string wholeKey ), ( "round", E.int round ), ( "last", E.bool last ) ] )
        ]


key : Int -> String
key layer =
    "layer-" ++ String.fromInt layer


wholeKey : String
wholeKey =
    "whole"


{-| No more of the stream's tokens are wanted than the most that are drawn.
-}
streamAsked : Place -> String -> Extent -> Painting -> Int -> E.Value
streamAsked place source extent painting most =
    asked "stream"
        (StreamAt place)
        [ ( "source", E.string source )
        , ( "paint", paint extent painting )
        , ( "stages", E.int place.after )
        , ( "limit", E.int most )
        ]


asked : String -> Asked -> List ( String, E.Value ) -> E.Value
asked what whose rest =
    E.object (( "ask", E.string what ) :: ( "id", E.string (idOf whose) ) :: rest)


paint : Extent -> Painting -> E.Value
paint extent painting =
    E.object
        [ ( "parts", E.list (E.list (E.list E.float)) painting.parts )
        , ( "each", E.list (Painting.encode extent) painting.each )
        , ( "then", E.list (Painting.encode extent) painting.together )
        ]


idOf : Asked -> String
idOf whose =
    let
        numbered what numbers =
            String.join " " (what :: List.map String.fromInt numbers)
    in
    case whose of
        FontFor layer ->
            numbered "font" [ layer ]

        LayerPainted layer round ->
            numbered "painted" [ layer, round ]

        StreamAt place ->
            numbered "stream" [ place.painting, place.after ]


whoseId : String -> Maybe Asked
whoseId id =
    case String.words id |> List.map (\word -> ( word, String.toInt word )) of
        [ ( "font", _ ), ( _, Just layer ) ] ->
            Just (FontFor layer)

        [ ( "painted", _ ), ( _, Just layer ), ( _, Just round ) ] ->
            Just (LayerPainted layer round)

        [ ( "stream", _ ), ( _, Just painting ), ( _, Just after ) ] ->
            Just (StreamAt { painting = painting, after = after })

        _ ->
            Nothing



-- ANSWERS


{-| An answer to something this figure asked. (Other figures' answers
would not read as one; there are none on the picture's page.)
-}
answer : D.Decoder Answer
answer =
    let
        orWhy decoder =
            D.oneOf [ D.map Err (D.field "error" D.string), D.map Ok decoder ]
    in
    D.field "id" D.string
        |> D.andThen
            (\id ->
                case whoseId id of
                    Just (FontFor layer) ->
                        D.map (FontRead layer) (orWhy font)

                    Just (LayerPainted layer round) ->
                        D.map (LayerDone { layer = layer, round = round }) (orWhy painted)

                    Just (StreamAt place) ->
                        D.map (StreamRead place) (orWhy (D.field "tokens" (D.list (D.list D.float))))

                    Nothing ->
                        D.fail ("no answer to anything asked here: " ++ id)
            )


font : D.Decoder Font
font =
    D.map2 Font
        (D.field "ascent" D.float)
        (D.field "glyphs" (D.list (D.map2 Glyph (D.field "advance" D.float) (D.field "beziers" (D.list (D.list D.float))))))


painted : D.Decoder Painted
painted =
    D.map4 Painted
        (D.field "box" box)
        (D.field "counts" (D.list (D.list D.int)))
        (D.field "ms" D.float)
        (D.maybe (D.field "whole" (D.map2 Whole (D.field "box" box) (D.field "pixels" D.int))))


box : D.Decoder Box
box =
    D.list D.float
        |> D.andThen
            (\numbers ->
                case numbers of
                    [ left, top, width, height ] ->
                        D.succeed (Box left top width height)

                    _ ->
                        D.fail "a box is four numbers"
            )

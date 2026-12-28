port module PictureCheck exposing (main)

{-| The picture page's plan for a picture, without the page: what the figure would ask its host for.
-}

import Json.Encode as E
import Picture.Host as Host
import Picture.Painting as Painting exposing (Extent, Glyph)
import Picture.Scene as Scene exposing (Outline(..), Scene)
import Picture.Texture as Texture


port planned : E.Value -> Cmd msg


type alias Flags =
    { svg : String
    , fonts : List { text : String, ascent : Float, glyphs : List Glyph }
    }


main : Program Flags () Never
main =
    Platform.worker
        { init = \flags -> ( (), planned (plan flags) )
        , update = \_ model -> ( model, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }


plan : Flags -> E.Value
plan flags =
    case Scene.read flags.svg of
        Err why ->
            E.object [ ( "error", E.string why ) ]

        Ok scene ->
            E.object
                [ ( "textures", E.string (Texture.inNile scene) )
                , ( "width", E.float scene.width )
                , ( "height", E.float scene.height )
                , ( "layers", E.list identity (List.indexedMap (layer flags scene) scene.shapes) )
                ]


layer : Flags -> Scene -> Int -> Scene.Shape -> E.Value
layer flags scene index shape =
    let
        font =
            case shape.outline of
                Text words ->
                    List.filter (\known -> known.text == words.text) flags.fonts
                        |> List.head
                        |> Maybe.map (\known -> { ascent = known.ascent, glyphs = known.glyphs })

                Path _ ->
                    Nothing

        extent : Extent
        extent =
            { width = round scene.width, height = round scene.height, perUnit = 1 }
    in
    E.object
        [ ( "name", E.string shape.name )
        , ( "asked"
          , Host.layerAsked { layer = index, round = 0, last = index == 0 } "" extent (Painting.paintings extent (Maybe.withDefault Painting.noFont font) shape)
          )
        ]

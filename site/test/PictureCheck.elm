port module PictureCheck exposing (main)

{-| The picture page's plan for a picture, without the page: the file read,
the Nile written for its gradients, and each shape's paintings as the page
would ask for them. The test beside this (picture.test.ts) runs the plan
with the compiled Nile, so that what the page does is tested short of the
browser's part.
-}

import Json.Encode as E
import Picture.Painting as Painting exposing (Glyph)
import Picture.Scene as Scene exposing (Outline(..), Scene)


port planned : E.Value -> Cmd msg


{-| The SVG file's text, and the outlines of the letters of each line of
text in it, which a page asks its host for.
-}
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
                [ ( "textures", E.string (Painting.gradientsInNile scene) )
                , ( "width", E.float scene.width )
                , ( "height", E.float scene.height )
                , ( "layers", E.list (layer flags scene) scene.shapes )
                ]


layer : Flags -> Scene -> Scene.Shape -> E.Value
layer flags scene shape =
    let
        font =
            case shape.outline of
                Text words ->
                    List.filter (\known -> known.text == words.text) flags.fonts
                        |> List.head
                        |> Maybe.map (\known -> { ascent = known.ascent, glyphs = known.glyphs })

                Path _ ->
                    Nothing

        sized =
            { width = round scene.width, height = round scene.height, scale = 1 }
    in
    E.object
        [ ( "name", E.string shape.name )
        , ( "paints"
          , E.list Painting.encode (Painting.of_ sized (Maybe.withDefault { ascent = 0, glyphs = [] } font) shape)
          )
        ]

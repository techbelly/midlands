module Page.Picture exposing (main)

{-| A whole picture, drawn by gezira.

The picture is an SVG file. This figure reads it into shapes
(Picture.Scene), writes a texture in Nile for each of its gradients
(Picture.Texture), compiles that with gezira and roda, and then has the
shapes painted one by one, back to front. Each shape is a stream of path
commands, or of a font's outlines, taken through Nile processes by name
until it is pixels (Picture.Painting).

Elm cannot run the code it generates, read a font or fill a canvas, so the
figure's host does those (site/host.js, asked through Picture.Host). The
host keeps each shape's pixels as a layer and says how many tokens there
were between the stages. The layers lie one on another to make the
picture, and can be pulled apart.

The browser draws the same file. Its drawing of each shape lies over that
shape's layer, unseen, to say which shape the pointer is on, and can be
shown beside gezira's.

-}

import Browser
import Dict
import Figure.Host exposing (fromHost, toHost)
import Figure.Number exposing (grouped)
import Figure.Source
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Html.Keyed
import Json.Decode as D
import Picture.Browser as Browser
import Picture.Host as Host exposing (Answer(..), Painted, Place)
import Picture.Painting as Painting exposing (Extent, Font, Painting, Stage(..), Token)
import Picture.Scene as Scene exposing (Outline(..), Paint(..), Scene, Shape)
import Picture.Stream
import Picture.Texture as Texture
import Process
import Svg
import Svg.Attributes as SA
import Task
import Umgeni.Compile as Compile
import Umgeni.Elaborate



-- ENTRY POINT


{-| The Nile to compile, the equations that say what Nile means, and the
picture: an SVG file's text.
-}
type alias Flags =
    { nile : List String
    , mooi : Umgeni.Elaborate.Sources
    , texts : List String
    , pixels : Float -- how many of the screen's pixels wide the figure is
    }


main : Program Flags Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , subscriptions = \_ -> fromHost (\said -> D.decodeValue Host.answer said |> Result.map Answered |> Result.withDefault Ignored)
        , view = view
        }


{-| The file is read at once. Compiling takes a moment, so the page is
shown first.
-}
init : Flags -> ( Model, Cmd Msg )
init flags =
    ( { flags = flags
      , picture = Result.andThen Scene.read (List.head flags.texts |> Result.fromMaybe "the page gave this figure no picture")
      , compiled = Nothing
      , layers = []
      , whole = Nothing
      , round = 0
      , chosen = Nothing
      , held = False
      , looking = Nothing
      , apart = 0
      , gezira = 0.5
      }
    , Task.perform (\_ -> Compile) (Process.sleep 30)
    )



-- TYPES


type alias Model =
    { flags : Flags
    , picture : Result String Scene
    , compiled : Maybe (Result String Compiled)
    , layers : List Layer -- one for each shape, back to front
    , whole : Maybe Host.Whole -- the whole picture, once the host has mixed it from the layers' pixels
    , round : Int -- how many times the picture has been painted again
    , chosen : Maybe Int -- the layer pointed at or clicked
    , held : Bool -- whether the chosen layer stays chosen as the pointer moves on
    , looking : Maybe Looking
    , apart : Float -- how far the layers are pulled apart, from 0 to 1
    , gezira : Float -- how much of the picture's width is gezira's drawing, from the left: the rest is the browser's
    }


type alias Compiled =
    { source : String -- the JavaScript the compiler wrote
    , textures : String -- the Nile this figure wrote for the gradients
    , extent : Extent
    }


type alias Layer =
    { shape : Shape
    , font : Maybe Font -- for text: its letters' outlines, once the host has read them
    , painted : Maybe (Result String Painted)
    }


{-| A stream of the chosen layer being looked at, and its tokens once the
host has sent them.
-}
type alias Looking =
    { place : Place
    , tokens : Result String (List Token)
    }


type Msg
    = Compile
    | Answered Answer
    | Pointed Int
    | Clicked Int
    | Looked Place
    | PulledApart Float
    | Compared Float
    | PaintAgain
    | Ignored



-- LOGIC


{-| The picture is painted at as many pixels as the screen shows it at, up
to one and a half to each of the drawing's units: every pixel painted is a
token, and a large picture is millions of them.
-}
pixelsPerUnit : Flags -> Scene -> Float
pixelsPerUnit flags scene =
    clamp 0.25 1.5 (flags.pixels / scene.width)


{-| The font the host reads letters' outlines from. The stylesheet gives
the browser the same file for the same text.
-}
fontFile : String
fontFile =
    "fonts/picture-serif.ttf"


{-| No more of a stream's tokens than this are drawn.
-}
mostTokensDrawn : Int
mostTokensDrawn =
    40000


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Compile ->
            case model.picture of
                Ok scene ->
                    askForAll
                        { model
                            | compiled = Just (compile model.flags scene)
                            , layers = List.map (\shape -> { shape = shape, font = Nothing, painted = Nothing }) scene.shapes
                        }

                Err _ ->
                    ( model, Cmd.none )

        Answered (FontRead index (Ok font)) ->
            askForLayersOnceFontsAreRead
                { model | layers = changeAt index (\layer -> { layer | font = Just font }) model.layers }

        Answered (FontRead index (Err why)) ->
            askForLayersOnceFontsAreRead
                { model | layers = changeAt index (\layer -> { layer | painted = Just (Err why) }) model.layers }

        Answered (LayerDone { layer, round } painted) ->
            if round == model.round then
                ( { model
                    | layers = changeAt layer (\one -> { one | painted = Just painted }) model.layers
                    , whole = wholeSaid painted model.whole
                  }
                , Cmd.none
                )

            else
                ( model, Cmd.none )

        Answered (StreamRead place tokens) ->
            ( { model | looking = Maybe.map (withTokens place tokens) model.looking }, Cmd.none )

        Pointed index ->
            if model.held || model.chosen == Just index then
                ( model, Cmd.none )

            else
                ( { model | chosen = Just index, looking = Nothing }, Cmd.none )

        Clicked index ->
            if model.held && model.chosen == Just index then
                ( { model | held = False }, Cmd.none )

            else if model.chosen == Just index then
                ( { model | held = True }, Cmd.none )

            else
                ( { model | chosen = Just index, held = True, looking = Nothing }, Cmd.none )

        Looked place ->
            if Maybe.map .place model.looking == Just place then
                ( { model | looking = Nothing }, Cmd.none )

            else
                ( { model | held = True, looking = Just { place = place, tokens = Ok [] } }, askForStream model place )

        PulledApart apart ->
            ( { model | apart = apart }, Cmd.none )

        Compared gezira ->
            ( { model | gezira = gezira }, Cmd.none )

        PaintAgain ->
            askForAll
                { model
                    | round = model.round + 1
                    , layers = List.map (\layer -> { layer | painted = Nothing }) model.layers
                    , whole = Nothing
                    , looking = Nothing
                }

        Ignored ->
            ( model, Cmd.none )


{-| The whole picture, if the host has just said what it came to; else as
it was.
-}
wholeSaid : Result String Painted -> Maybe Host.Whole -> Maybe Host.Whole
wholeSaid painted before =
    case Result.toMaybe painted |> Maybe.andThen .whole of
        Just whole ->
            Just whole

        Nothing ->
            before


withTokens : Place -> Result String (List Token) -> Looking -> Looking
withTokens place tokens looking =
    if looking.place == place then
        { looking | tokens = tokens }

    else
        looking


{-| gezira and roda, with a texture for each of the picture's gradients.
-}
compile : Flags -> Scene -> Result String Compiled
compile flags scene =
    let
        textures =
            Texture.inNile scene

        perUnit =
            pixelsPerUnit flags scene
    in
    Compile.compile Compile.defaults flags.mooi (flags.nile ++ [ textures ])
        |> Result.map
            (\compiled ->
                { source = compiled.source
                , textures = textures
                , extent = { width = round (scene.width * perUnit), height = round (scene.height * perUnit), perUnit = perUnit }
                }
            )


{-| The whole picture asked for. The host mixes it from the layers'
pixels as it paints them, and for that wants the layer in front first. So
text is asked for its letters before anything is painted, and the layers
are asked for when the last of the letters have come.
-}
askForAll : Model -> ( Model, Cmd Msg )
askForAll model =
    case List.filterMap identity (List.indexedMap fontWanted model.layers) of
        [] ->
            ( model, askForLayers model )

        fonts ->
            ( model, Cmd.batch fonts )


{-| A text layer's letters asked for, if it has not got them.
-}
fontWanted : Int -> Layer -> Maybe (Cmd Msg)
fontWanted index layer =
    case ( layer.shape.outline, waitsForFont layer ) of
        ( Text words, True ) ->
            Just (toHost (Host.fontAsked index { file = fontFile, text = words.text }))

        _ ->
            Nothing


{-| Whether a layer is text whose letters have not come, and have not
failed to.
-}
waitsForFont : Layer -> Bool
waitsForFont layer =
    case layer.shape.outline of
        Text _ ->
            layer.font == Nothing && failed layer == Nothing

        Path _ ->
            False


askForLayersOnceFontsAreRead : Model -> ( Model, Cmd Msg )
askForLayersOnceFontsAreRead model =
    if List.any waitsForFont model.layers then
        ( model, Cmd.none )

    else
        ( model, askForLayers model )


{-| Every layer that can be painted asked for, front first: the one at the
back is the last, and says so.
-}
askForLayers : Model -> Cmd Msg
askForLayers model =
    let
        toPaint =
            List.indexedMap Tuple.pair model.layers
                |> List.filter (\( _, layer ) -> failed layer == Nothing)
                |> List.map Tuple.first

        atTheBack =
            List.head toPaint
    in
    -- Elm sends a batch to a port last first, which is front first here.
    Cmd.batch (List.map (\index -> askFor model { atTheBack = Just index == atTheBack } index) toPaint)


askFor : Model -> { atTheBack : Bool } -> Int -> Cmd Msg
askFor model { atTheBack } index =
    case ( model.compiled, nth index model.layers ) of
        ( Just (Ok compiled), Just layer ) ->
            toHost (Host.layerAsked { layer = index, round = model.round, last = atTheBack } compiled.source compiled.extent (paintingsOf compiled layer))

        _ ->
            Cmd.none


paintingsOf : Compiled -> Layer -> List Painting
paintingsOf compiled layer =
    Painting.paintings compiled.extent (Maybe.withDefault Painting.noFont layer.font) layer.shape


{-| The stream at a place in the chosen layer, asked for: unless it is the
last, which is the layer's pixels and is on the picture already.
-}
askForStream : Model -> Place -> Cmd Msg
askForStream model place =
    case ( model.compiled, chosenLayer model ) of
        ( Just (Ok compiled), Just layer ) ->
            case nth place.painting (paintingsOf compiled layer) of
                Just painting ->
                    if place.after >= List.length (Painting.stages painting) then
                        Cmd.none

                    else
                        toHost (Host.streamAsked place compiled.source compiled.extent painting mostTokensDrawn)

                Nothing ->
                    Cmd.none

        _ ->
            Cmd.none


chosenLayer : Model -> Maybe Layer
chosenLayer model =
    model.chosen |> Maybe.andThen (\index -> nth index model.layers)


{-| The stage whose stream is being looked at.
-}
stageLookedAt : Compiled -> Layer -> Looking -> Maybe Stage
stageLookedAt compiled layer looking =
    nth looking.place.painting (paintingsOf compiled layer)
        |> Maybe.andThen (\painting -> nth (looking.place.after - 1) (Painting.stages painting))


{-| The item so many along a list, counting from 0.
-}
nth : Int -> List a -> Maybe a
nth index items =
    List.head (List.drop index items)


changeAt : Int -> (a -> a) -> List a -> List a
changeAt index change items =
    List.indexedMap
        (\place item ->
            if place == index then
                change item

            else
                item
        )
        items



-- VIEW


view : Model -> Html Msg
view model =
    case ( model.picture, model.compiled ) of
        ( Err why, _ ) ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        ( Ok scene, Nothing ) ->
            Html.figure [ HA.class "picture-figure waiting" ] [ frame scene 0 [] [] [], Html.figcaption [] [ Html.text "Compiling gezira…" ] ]

        ( Ok _, Just (Err why) ) ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        ( Ok scene, Just (Ok compiled) ) ->
            Html.figure [ HA.class "picture-figure" ]
                [ definitions scene
                , frame scene model.apart (mixedWhole model compiled.extent) (join model) (List.indexedMap (sheet model scene compiled) model.layers)
                , Html.figcaption [] [ Html.text (summary model compiled) ]
                , controls model
                , underThePicture model scene compiled
                ]


{-| How the pile of sheets is seen when it is pulled all the way apart:
tipped back and turned, in degrees; smaller, so that it stays in the
figure; and as tall, from the lowest sheet to the highest, as so many
hundredths of the figure's width. The frame is given room above and below
for it, as shares of its width. All found by eye.
-}
pile : { tippedBack : Float, turned : Float, smallerBy : Float, height : Float, roomAbove : Float, roomBelow : Float }
pile =
    { tippedBack = 42, turned = -21, smallerBy = 0.3, height = 43, roomAbove = 0.03, roomBelow = 0.09 }


{-| The picture's place on the page: as wide as the figure, and as tall as
the drawing's shape makes that.
-}
frame : Scene -> Float -> List (Html Msg) -> List (Html Msg) -> List ( String, Html Msg ) -> Html Msg
frame scene apart under over sheets =
    let
        degrees angle =
            String.fromFloat (angle * apart) ++ "deg"
    in
    Html.div
        [ HA.class "picture"
        , HA.attribute "role" "img"
        , HA.attribute "aria-label" scene.title
        , HA.style "aspect-ratio" (String.fromFloat scene.width ++ " / " ++ String.fromFloat scene.height)
        , HA.style "margin" (percent (pile.roomAbove * apart) ++ " 0 " ++ percent (pile.roomBelow * apart))
        ]
        (under
            ++ (Html.Keyed.node "div"
                    [ HA.class "picture-sheets"
                    , HA.style "transform"
                        ("rotateX(" ++ degrees pile.tippedBack ++ ") rotateZ(" ++ degrees pile.turned ++ ") scale(" ++ String.fromFloat (1 - pile.smallerBy * apart) ++ ")")
                    ]
                    sheets
                    :: over
               )
        )


{-| Whether what is seen is the whole picture as the host mixed it: when
it has, and the picture lies flat with no layer picked out of it. Pulled
apart, or with a layer being looked at, it is the layers one by one.
-}
seenWhole : Model -> Bool
seenWhole model =
    model.whole /= Nothing && model.apart == 0 && model.looking == Nothing


{-| The whole picture under the sheets, as far across as gezira's drawing
is shown.
-}
mixedWhole : Model -> Extent -> List (Html Msg)
mixedWhole model extent =
    case ( model.whole, seenWhole model ) of
        ( Just whole, True ) ->
            [ Html.div
                [ HA.class "picture-gezira", HA.style "clip-path" ("inset(0 " ++ percent (1 - model.gezira) ++ " 0 0)") ]
                [ pixelsIn extent Host.wholeKey whole.box ]
            ]

        _ ->
            []


{-| The pixels the host keeps under a key, in their box on the picture.
The host fills the canvas.
-}
pixelsIn : Extent -> String -> Host.Box -> Html Msg
pixelsIn extent key box =
    Html.node "nile-layer"
        [ HA.attribute "paint" key
        , HA.style "left" (percent (box.left / toFloat extent.width))
        , HA.style "top" (percent (box.top / toFloat extent.height))
        , HA.style "width" (percent (box.width / toFloat extent.width))
        , HA.style "height" (percent (box.height / toFloat extent.height))
        ]
        []


{-| Where gezira's drawing stops and the browser's starts, while both are
shown and the picture lies flat.
-}
join : Model -> List (Html Msg)
join model =
    if model.gezira > 0 && model.gezira < 1 && model.apart == 0 then
        [ Html.div [ HA.class "picture-join", HA.style "left" (percent model.gezira) ]
            [ Html.span [] [ Html.text "gezira" ], Html.span [] [ Html.text "your browser" ] ]
        ]

    else
        []


{-| The file's gradients, where the browser's drawing of each shape can
find them.
-}
definitions : Scene -> Html Msg
definitions scene =
    Svg.svg [ SA.width "0", SA.height "0", HA.style "position" "absolute" ]
        [ Svg.defs [] (List.map (Browser.drawing []) scene.definitions) ]


{-| One layer, on a sheet the size of the picture.
-}
sheet : Model -> Scene -> Compiled -> Int -> Layer -> ( String, Html Msg )
sheet model scene compiled index layer =
    let
        -- in hundredths of the figure's width: the middle sheet stays where it is
        lift =
            model.apart * pile.height * (toFloat index / toFloat (max 1 (List.length model.layers - 1)) - 0.5)

        chosen =
            model.chosen == Just index
    in
    ( String.fromInt index
    , Html.div
        [ HA.class "picture-sheet"
        , HA.classList [ ( "chosen", chosen ), ( "dimmed", model.looking /= Nothing && not chosen ), ( "apart", model.apart > 0 ) ]
        , HA.style "transform" ("translateZ(" ++ String.fromFloat lift ++ "cqw)")
        ]
        (List.filterMap identity
            [ Just (gezirasPixels model compiled.extent index layer)
            , browsersDrawing model scene layer
            , Just (feelingThePointer scene index layer)
            , streamOver model compiled index layer
            ]
        )
    )


{-| A layer's pixels in their box on the sheet, as far across as gezira's
drawing is shown. They are kept but not seen while the whole picture is.
-}
gezirasPixels : Model -> Extent -> Int -> Layer -> Html Msg
gezirasPixels model extent index layer =
    Html.div
        [ HA.class "picture-gezira"
        , HA.style "clip-path" ("inset(0 " ++ percent (1 - model.gezira) ++ " 0 0)")
        , HA.style "visibility"
            (if seenWhole model then
                "hidden"

             else
                "visible"
            )
        ]
        (case layer.painted of
            Just (Ok done) ->
                [ pixelsIn extent (Host.key index) done.box ]

            _ ->
                []
        )


{-| The browser's drawing of the layer's shape, where that is being shown.
-}
browsersDrawing : Model -> Scene -> Layer -> Maybe (Html Msg)
browsersDrawing model scene layer =
    if model.gezira < 1 then
        Just
            (Svg.svg [ wholePicture scene, SA.class "picture-browser", HA.style "clip-path" ("inset(0 0 0 " ++ percent model.gezira ++ ")") ]
                [ Browser.drawing [] layer.shape.written ]
            )

    else
        Nothing


{-| The browser's drawing again, unseen: it is the browser that knows
which shape the pointer is over.
-}
feelingThePointer : Scene -> Int -> Layer -> Html Msg
feelingThePointer scene index layer =
    Svg.svg [ wholePicture scene, SA.class "picture-feel" ]
        [ Browser.drawing [ HE.onMouseEnter (Pointed index), HE.onClick (Clicked index) ] (Browser.easierToPointAt layer.shape.written) ]


{-| The stream being looked at, drawn over the chosen layer.
-}
streamOver : Model -> Compiled -> Int -> Layer -> Maybe (Html Msg)
streamOver model compiled index layer =
    let
        -- a stream is in the drawing's units until it has been through the view
        perUnit stage =
            case stage of
                ShapeCubics _ ->
                    compiled.extent.perUnit

                _ ->
                    1

        drawn looking stage =
            Picture.Stream.view compiled.extent
                { tokens = Painting.gives stage, perUnit = perUnit stage }
                (Result.withDefault [] looking.tokens)
    in
    if model.chosen == Just index then
        model.looking |> Maybe.andThen (\looking -> Maybe.map (drawn looking) (stageLookedAt compiled layer looking))

    else
        Nothing


wholePicture : Scene -> Svg.Attribute msg
wholePicture scene =
    SA.viewBox ("0 0 " ++ String.fromFloat scene.width ++ " " ++ String.fromFloat scene.height)


percent : Float -> String
percent share =
    String.fromFloat (100 * share) ++ "%"



-- WHAT IS SAID UNDER THE PICTURE


{-| How much was painted, and how long it took: or what went wrong.
-}
summary : Model -> Compiled -> String
summary model compiled =
    let
        done =
            List.filterMap (\layer -> layer.painted |> Maybe.andThen Result.toMaybe) model.layers

        pixelsPainted =
            List.sum (List.map (\layer -> List.sum (List.filterMap last layer.counts)) done)

        -- gezira's and roda's, and the textures this figure wrote for the gradients
        linesOfNile =
            List.sum (List.map (\source -> List.length (String.lines source)) (model.flags.nile ++ [ compiled.textures ]))
    in
    case List.filterMap failed model.layers of
        why :: _ ->
            why

        [] ->
            if List.length done < List.length model.layers then
                "Painting: " ++ String.fromInt (List.length done) ++ " of " ++ String.fromInt (List.length model.layers) ++ " shapes."

            else
                String.join " "
                    [ String.fromInt (List.length done)
                    , "shapes,"
                    , grouped pixelsPainted
                    , "pixels painted, in"
                    , grouped (round (List.sum (List.map .ms done)))
                    , "ms, by"
                    , grouped linesOfNile
                    , "lines of Nile, compiled on this page."
                    ]


{-| What went wrong with a layer, if something did.
-}
failed : Layer -> Maybe String
failed layer =
    case layer.painted of
        Just (Err why) ->
            Just ("The page could not paint " ++ layer.shape.name ++ ": " ++ why)

        _ ->
            Nothing


last : List a -> Maybe a
last items =
    List.head (List.reverse items)


controls : Model -> Html Msg
controls model =
    let
        slider label value changed =
            Html.label []
                [ Html.text label
                , Html.input
                    [ HA.type_ "range"
                    , HA.min "0"
                    , HA.max "1"
                    , HA.step "0.01"
                    , HA.value (String.fromFloat value)
                    , HE.onInput (\text -> changed (String.toFloat text |> Maybe.withDefault value))
                    ]
                    []
                ]
    in
    Html.div [ HA.class "picture-controls" ]
        [ slider "Pull the layers apart" model.apart PulledApart
        , slider "Your browser's drawing, from the right" (1 - model.gezira) (\share -> Compared (1 - share))
        , Html.button [ HA.class "act", HE.onClick PaintAgain ] [ Html.text "Paint it again" ]
        ]


{-| The chosen layer: what it is, and for each painting of it the steps
its stream takes from the file to pixels. Under those, the Nile of the
step being looked at, or of the gradient the layer is painted with.
-}
underThePicture : Model -> Scene -> Compiled -> Html Msg
underThePicture model scene compiled =
    case chosenLayer model of
        Nothing ->
            Html.p [ HA.class "picture-said small" ] [ Html.text "Point at a part of the picture to see how it was painted. Click it to keep it." ]

        Just layer ->
            let
                counts =
                    layer.painted |> Maybe.andThen Result.toMaybe |> Maybe.map .counts |> Maybe.withDefault []

                countsOf index =
                    nth index counts |> Maybe.withDefault []

                nile =
                    case model.looking |> Maybe.andThen (stageLookedAt compiled layer) of
                        Just stage ->
                            [ inNile model compiled stage ]

                        Nothing ->
                            List.filterMap (textureOf scene) (List.filterMap identity [ layer.shape.fill, Maybe.map .paint layer.shape.stroke ])
            in
            Html.div [ HA.class "picture-said" ]
                (Html.p [] [ Html.b [] [ Html.text layer.shape.name ], Html.small [] [ Html.text (howHeld model) ] ]
                    :: List.indexedMap (\index painting -> steps model.looking index painting (countsOf index)) (paintingsOf compiled layer)
                    ++ complaint model.looking
                    ++ nile
                )


{-| Whether the chosen layer is being kept, and how to change that.
-}
howHeld : Model -> String
howHeld model =
    if model.held then
        " (kept: click it again to let it go)"

    else
        " (click it to keep it)"


{-| What the host said, if it could not send the stream being looked at.
-}
complaint : Maybe Looking -> List (Html Msg)
complaint looking =
    case Maybe.map .tokens looking of
        Just (Err why) ->
            [ Html.p [ HA.class "error" ] [ Html.text why ] ]

        _ ->
            []


{-| One painting's steps: what the stream starts as, and each stage with
how many tokens came out of it. A step can be chosen, to see its tokens on
the picture and its Nile below.
-}
steps : Maybe Looking -> Int -> Painting -> List Int -> Html Msg
steps looking index painting counts =
    let
        amount after =
            Maybe.withDefault "…" (Maybe.map grouped (nth after counts))

        step before stage =
            let
                place =
                    { painting = index, after = before + 1 }
            in
            [ Html.span [ HA.class "arrow" ] [ Html.text "→" ]
            , Html.button
                [ pressed (Maybe.map .place looking == Just place), HE.onClick (Looked place) ]
                [ Html.text (Painting.written stage)
                , Html.small [] [ Html.text (amount place.after ++ " " ++ Painting.noun (Painting.gives stage)) ]
                , bar (nth place.after counts)
                ]
            ]
    in
    Html.div [ HA.class "pipeline steps" ]
        (Html.span [ HA.class "what" ] [ Html.text painting.what ]
            :: Html.span [ HA.class "starts" ] [ Html.text (amount 0 ++ " " ++ Painting.noun painting.starts), bar (nth 0 counts) ]
            :: List.concat (List.indexedMap step (Painting.stages painting))
        )


pressed : Bool -> Html.Attribute msg
pressed is =
    HA.attribute "aria-pressed"
        (if is then
            "true"

         else
            "false"
        )


{-| How many tokens, as a bar: ten times as many is as much more bar, and
ten million would fill it.
-}
bar : Maybe Int -> Html msg
bar count =
    Html.span
        [ HA.class "amount"
        , HA.style "width" (percent (logBase 10 (toFloat (max 1 (Maybe.withDefault 1 count))) / 7))
        ]
        []


{-| What a stage is, in Nile: its definition as gezira, roda or this
figure wrote it.
-}
inNile : Model -> Compiled -> Stage -> Html Msg
inNile model compiled stage =
    let
        defined name =
            List.head (List.filterMap (Figure.Source.definition name) (model.flags.nile ++ [ compiled.textures ]))
    in
    Figure.Source.view (String.join "\n\n" (List.filterMap defined (Painting.reads stage)))


{-| The Nile this figure wrote for a gradient, if that is what a paint is.
-}
textureOf : Scene -> Paint -> Maybe (Html Msg)
textureOf scene paint =
    case paint of
        Graded name ->
            Dict.get name scene.gradients
                |> Maybe.map (\gradient -> Figure.Source.view (Texture.written name gradient))

        Flat _ ->
            Nothing

module Page.Picture exposing (main)

{-| A whole picture, drawn by gezira.

The picture is an SVG file. The page reads it into shapes (Picture.Scene),
writes a texture in Nile for each of its gradients, compiles that with
gezira and roda, and then paints the shapes one by one, back to front. Each
shape is a stream of path commands or of a font's outlines, taken through
Nile processes by name until it is pixels (Picture.Painting).

Elm cannot run the code it generates, read a font or fill a canvas, so the
page does those (site/host.js): it keeps each shape's pixels as a layer and
tells this figure how many tokens there were between the stages. The
layers lie one on another to make the picture, and can be pulled apart.
The browser's own drawing of the same file lies under them, unseen, to say
which shape the pointer is over, and can be shown beside gezira's.

-}

import Browser
import Dict
import Figure.Host exposing (fromHost, toHost)
import Figure.Number exposing (decimal)
import Figure.Source
import Figure.Xml as Xml
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Html.Keyed
import Json.Decode as D
import Json.Encode as E
import Picture.Painting as Painting exposing (Glyph, Painting, Stage, View)
import Picture.Scene as Scene exposing (Outline(..), Paint(..), Scene, Shape)
import Process
import Svg exposing (Svg)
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
        , subscriptions = \_ -> fromHost (\said -> D.decodeValue answer said |> Result.withDefault Ignored)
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
      , round = 0
      , chosen = Nothing
      , looking = Nothing
      , apart = 0
      , gezira = 1
      }
    , Task.perform (\_ -> Compile) (Process.sleep 30)
    )



-- TYPES


type alias Model =
    { flags : Flags
    , picture : Result String Scene
    , compiled : Maybe (Result String Compiled)
    , layers : List Layer -- one for each shape, back to front
    , round : Int -- how many times the picture has been painted: a layer's pixels are kept under this and its number
    , chosen : Maybe Int -- the layer the pointer was last over
    , looking : Maybe Looking
    , apart : Float -- how far the layers are pulled apart, from 0 to 1
    , gezira : Float -- how much of the picture's width is gezira's drawing, from the left: the rest is the browser's
    }


type alias Compiled =
    { source : String -- the JavaScript the compiler wrote
    , textures : String -- the Nile this page wrote for the gradients
    , view : View
    }


type alias Layer =
    { shape : Shape
    , font : Maybe Font -- for text: its letters' outlines, once the page has read them
    , painted : Maybe (Result String Painted)
    }


type alias Font =
    { ascent : Float
    , glyphs : List Glyph
    }


{-| What the page says of a layer it has painted: the box its pixels are
in, and for each painting how many tokens there were before the first
stage and after each one.
-}
type alias Painted =
    { key : String
    , box : Box
    , counts : List (List Int)
    , ms : Float
    }


type alias Box =
    { left : Float
    , top : Float
    , width : Float
    , height : Float
    }


{-| A stream being looked at: the one after so many stages of one of the
chosen layer's paintings.
-}
type alias Looking =
    { painting : Int
    , stages : Int
    , tokens : Maybe (List (List Float))
    }


type Msg
    = Compile
    | GotFont Int (Result String Font)
    | GotPainted Int Int (Result String Painted)
    | GotStream Int Int (Result String (List (List Float)))
    | Chose Int
    | Looked Int Int
    | PulledApart Float
    | Compared Float
    | PaintAgain
    | Ignored



-- LOGIC


{-| How many pixels the picture is painted at to one of the drawing's
units: as many as the screen shows it at, up to a limit, since every pixel
painted is a token.
-}
pixelsToAUnit : Flags -> Scene -> Float
pixelsToAUnit flags scene =
    clamp 0.25 1.5 (toFloat (round (20 * flags.pixels / scene.width)) / 20)


{-| The font the page reads letters' outlines from. The stylesheet gives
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
                    paintAll { model | compiled = Just (compile model.flags scene), layers = List.map (\shape -> Layer shape Nothing Nothing) scene.shapes }

                Err _ ->
                    ( model, Cmd.none )

        GotFont index font ->
            case font of
                Ok read ->
                    paintOne index { model | layers = at index (\layer -> { layer | font = Just read }) model.layers }

                Err why ->
                    ( { model | layers = at index (\layer -> { layer | painted = Just (Err why) }) model.layers }, Cmd.none )

        GotPainted index round painted ->
            if round == model.round then
                ( { model | layers = at index (\layer -> { layer | painted = Just painted }) model.layers }, Cmd.none )

            else
                ( model, Cmd.none )

        GotStream painting stages tokens ->
            case model.looking of
                Just looking ->
                    if looking.painting == painting && looking.stages == stages then
                        ( { model | looking = Just { looking | tokens = Result.toMaybe tokens } }, Cmd.none )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Chose index ->
            if model.chosen == Just index then
                ( model, Cmd.none )

            else
                ( { model | chosen = Just index, looking = Nothing }, Cmd.none )

        Looked painting stages ->
            if Maybe.map (\looking -> ( looking.painting, looking.stages )) model.looking == Just ( painting, stages ) then
                ( { model | looking = Nothing }, Cmd.none )

            else
                ( { model | looking = Just { painting = painting, stages = stages, tokens = Nothing } }
                , askForStream model painting stages
                )

        PulledApart apart ->
            ( { model | apart = apart }, Cmd.none )

        Compared gezira ->
            ( { model | gezira = gezira }, Cmd.none )

        PaintAgain ->
            paintAll { model | round = model.round + 1, layers = List.map (\layer -> { layer | painted = Nothing }) model.layers, looking = Nothing }

        Ignored ->
            ( model, Cmd.none )


{-| The item so many along a list, counting from 0.
-}
nth : Int -> List a -> Maybe a
nth index items =
    List.head (List.drop index items)


at : Int -> (a -> a) -> List a -> List a
at index change items =
    List.indexedMap
        (\i item ->
            if i == index then
                change item

            else
                item
        )
        items


{-| gezira and roda, with a texture for each of the picture's gradients.
-}
compile : Flags -> Scene -> Result String Compiled
compile flags scene =
    let
        textures =
            Painting.gradientsInNile scene
    in
    Compile.compile Compile.defaults flags.mooi (flags.nile ++ [ textures ])
        |> Result.map
            (\compiled ->
                { source = compiled.source
                , textures = textures
                , view =
                    { width = round (scene.width * pixelsToAUnit flags scene)
                    , height = round (scene.height * pixelsToAUnit flags scene)
                    , scale = pixelsToAUnit flags scene
                    }
                }
            )


{-| Every layer asked for, back to front. Text asks for its font first.
-}
paintAll : Model -> ( Model, Cmd Msg )
paintAll model =
    let
        asked =
            List.indexedMap (\index _ -> Tuple.second (paintOne index model)) model.layers
    in
    -- Elm sends a batch to a port last first. Turned round, the page is asked back to front.
    ( model, Cmd.batch (List.reverse asked) )


paintOne : Int -> Model -> ( Model, Cmd Msg )
paintOne index model =
    case ( model.compiled, nth index model.layers ) of
        ( Just (Ok compiled), Just layer ) ->
            case ( layer.shape.outline, layer.font ) of
                ( Text words, Nothing ) ->
                    ( model
                    , toHost
                        (E.object
                            [ ( "ask", E.string "glyphs" )
                            , ( "id", E.string ("font " ++ String.fromInt index) )
                            , ( "font", E.string fontFile )
                            , ( "text", E.string words.text )
                            ]
                        )
                    )

                _ ->
                    ( model
                    , toHost
                        (E.object
                            [ ( "ask", E.string "paint" )
                            , ( "id", E.string (String.join " " [ "painted", String.fromInt index, String.fromInt model.round ]) )
                            , ( "source", E.string compiled.source )
                            , ( "key", E.string (key model.round index) )
                            , ( "paints", E.list Painting.encode (paintings compiled layer) )
                            ]
                        )
                    )

        _ ->
            ( model, Cmd.none )


paintings : Compiled -> Layer -> List Painting
paintings compiled layer =
    Painting.of_ compiled.view (Maybe.withDefault { ascent = 0, glyphs = [] } layer.font) layer.shape


{-| The name a layer's pixels are kept under.
-}
key : Int -> Int -> String
key round index =
    "layer-" ++ String.fromInt index ++ "-" ++ String.fromInt round


askForStream : Model -> Int -> Int -> Cmd Msg
askForStream model painting stages =
    case ( model.compiled, model.chosen |> Maybe.andThen (\index -> nth index model.layers) ) of
        ( Just (Ok compiled), Just layer ) ->
            case nth painting (paintings compiled layer) of
                Just one ->
                    if stages >= List.length (one.each ++ one.then_) then
                        -- the last stream is the pixels, which the picture shows already
                        Cmd.none

                    else
                        toHost
                            (E.object
                                [ ( "ask", E.string "stream" )
                                , ( "id", E.string (String.join " " [ "stream", String.fromInt painting, String.fromInt stages ]) )
                                , ( "source", E.string compiled.source )
                                , ( "paint", Painting.encode one )
                                , ( "stages", E.int stages )
                                , ( "limit", E.int mostTokensDrawn )
                                ]
                            )

                Nothing ->
                    Cmd.none

        _ ->
            Cmd.none



-- WHAT THE PAGE ANSWERS


{-| An answer carries the id of what was asked, and the id says what the
answer is to.
-}
answer : D.Decoder Msg
answer =
    let
        orWhy decoder =
            D.oneOf [ D.map Err (D.field "error" D.string), D.map Ok decoder ]

        number text =
            String.toInt text |> Maybe.withDefault 0
    in
    D.field "id" D.string
        |> D.andThen
            (\id ->
                case String.words id of
                    [ "font", index ] ->
                        D.map (GotFont (number index)) (orWhy fontRead)

                    [ "painted", index, round ] ->
                        D.map (GotPainted (number index) (number round)) (orWhy (paintedUnder (key (number round) (number index))))

                    [ "stream", painting, stages ] ->
                        D.map (GotStream (number painting) (number stages)) (orWhy (D.field "tokens" (D.list (D.list D.float))))

                    _ ->
                        D.succeed Ignored
            )


fontRead : D.Decoder Font
fontRead =
    D.map2 Font
        (D.field "ascent" D.float)
        (D.field "glyphs" (D.list (D.map2 Glyph (D.field "advance" D.float) (D.field "beziers" (D.list (D.list D.float))))))


paintedUnder : String -> D.Decoder Painted
paintedUnder under =
    D.map3 (Painted under)
        (D.field "box" box)
        (D.field "counts" (D.list (D.list D.int)))
        (D.field "ms" D.float)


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



-- VIEW


view : Model -> Html Msg
view model =
    case ( model.picture, model.compiled ) of
        ( Err why, _ ) ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        ( Ok scene, Nothing ) ->
            Html.figure [ HA.class "picture-figure waiting" ] [ frame scene 0 [] [], Html.figcaption [] [ Html.text "Compiling gezira…" ] ]

        ( Ok _, Just (Err why) ) ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        ( Ok scene, Just (Ok compiled) ) ->
            Html.figure [ HA.class "picture-figure" ]
                [ definitions scene
                , frame scene model.apart (join model) (List.indexedMap (sheet model scene compiled) model.layers)
                , Html.figcaption [] [ Html.text (summary model) ]
                , controls model
                , chosenLayer model scene compiled
                ]


{-| The picture's place on the page: as wide as the figure, and as tall as
the drawing's shape makes that. Pulled apart, the sheets are seen from
above and to one side.
-}
frame : Scene -> Float -> List (Html Msg) -> List ( String, Html Msg ) -> Html Msg
frame scene apart over sheets =
    Html.div
        [ HA.class "picture"
        , HA.attribute "role" "img"
        , HA.attribute "aria-label" scene.title
        , HA.style "aspect-ratio" (String.fromFloat scene.width ++ " / " ++ String.fromFloat scene.height)
        , HA.style "margin" (percent (0.03 * apart) ++ " 0 " ++ percent (0.09 * apart))
        ]
        (Html.Keyed.node "div"
            [ HA.class "picture-sheets"
            , HA.style "transform"
                ("rotateX("
                    ++ String.fromFloat (42 * apart)
                    ++ "deg) rotateZ("
                    ++ String.fromFloat (-21 * apart)
                    ++ "deg) scale("
                    ++ String.fromFloat (1 - 0.3 * apart)
                    ++ ")"
                )
            ]
            sheets
            :: over
        )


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
        [ Svg.defs [] (List.map (drawnByBrowser []) scene.definitions) ]


{-| One layer, on a sheet the size of the picture: gezira's pixels, the
browser's drawing of the same shape where that is being shown, and the
browser's drawing again, unseen, to feel the pointer.
-}
sheet : Model -> Scene -> Compiled -> Int -> Layer -> ( String, Html Msg )
sheet model scene compiled index layer =
    let
        count =
            List.length model.layers

        -- how far this sheet is lifted, in hundredths of the figure's width
        lift =
            model.apart * 43 * (toFloat index / toFloat (max 1 (count - 1)) - 0.5)

        dimmed =
            model.looking /= Nothing && model.chosen /= Just index

        whole =
            SA.viewBox ("0 0 " ++ String.fromFloat scene.width ++ " " ++ String.fromFloat scene.height)
    in
    ( String.fromInt index
    , Html.div
        [ HA.class "picture-sheet"
        , HA.classList [ ( "chosen", model.chosen == Just index ), ( "dimmed", dimmed ), ( "apart", model.apart > 0 ) ]
        , HA.style "transform" ("translateZ(" ++ String.fromFloat lift ++ "cqw)")
        ]
        [ Html.div
            [ HA.class "picture-gezira", HA.style "clip-path" ("inset(0 " ++ percent (1 - model.gezira) ++ " 0 0)") ]
            [ pixels compiled.view layer ]
        , if model.gezira < 1 then
            Svg.svg [ whole, SA.class "picture-browser", HA.style "clip-path" ("inset(0 0 0 " ++ percent model.gezira ++ ")") ]
                [ drawnByBrowser [] layer.shape.written ]

          else
            Html.text ""
        , Svg.svg [ whole, SA.class "picture-feel" ]
            [ drawnByBrowser [ HE.onMouseEnter (Chose index), HE.onClick (Chose index) ] (easierToPointAt layer.shape.written) ]
        , case model.looking of
            Just looking ->
                if model.chosen == Just index then
                    stream compiled layer looking

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        ]
    )


{-| A layer's pixels, in their box on the sheet. The page fills the canvas.
-}
pixels : View -> Layer -> Html Msg
pixels sized layer =
    case layer.painted of
        Just (Ok done) ->
            Html.node "nile-layer"
                [ HA.attribute "paint" done.key
                , HA.style "left" (percent (done.box.left / toFloat sized.width))
                , HA.style "top" (percent (done.box.top / toFloat sized.height))
                , HA.style "width" (percent (done.box.width / toFloat sized.width))
                , HA.style "height" (percent (done.box.height / toFloat sized.height))
                ]
                []

        _ ->
            Html.text ""


percent : Float -> String
percent share =
    String.fromFloat (100 * share) ++ "%"


{-| A shape as the file writes it, for the browser to draw.
-}
drawnByBrowser : List (Html.Attribute Msg) -> Xml.Node -> Svg Msg
drawnByBrowser also node =
    case node of
        Xml.Element name attributes inside ->
            Svg.node name
                (List.map (\( said, value ) -> HA.attribute said value) attributes ++ also)
                (List.map (drawnByBrowser []) inside)

        Xml.Text text ->
            Svg.text text


{-| A thin line is hard to point at. The unseen drawing that feels the
pointer has its lines no thinner than nine of the drawing's units.
-}
easierToPointAt : Xml.Node -> Xml.Node
easierToPointAt node =
    let
        thickened ( said, value ) =
            if said == "stroke-width" then
                ( said, String.fromFloat (max 9 (String.toFloat value |> Maybe.withDefault 1)) )

            else
                ( said, value )
    in
    case node of
        Xml.Element name attributes inside ->
            Xml.Element name (List.map thickened attributes) inside

        Xml.Text _ ->
            node


{-| A stream's tokens drawn over the picture, as what they are: cubics and
Béziers as curves, edge samples as dots, spans as the stretches of row
they cover.
-}
stream : Compiled -> Layer -> Looking -> Html Msg
stream compiled layer looking =
    let
        stage =
            stageLookedAt compiled layer looking

        scale =
            case Maybe.map .process stage of
                Just "ShapeCubics" ->
                    compiled.view.scale

                _ ->
                    1

        drawn tokens =
            case Maybe.map .gives stage of
                Just "cubics" ->
                    [ Svg.path [ SA.class "curves", SA.d (String.join " " (List.map (cubic scale) tokens)) ] [] ]

                Just "Béziers" ->
                    [ Svg.path [ SA.class "curves", SA.d (String.join " " (List.map bezier tokens)) ] [] ]

                Just "edge samples" ->
                    [ Svg.path [ SA.class "samples", SA.d (String.join " " (List.map sample tokens)) ] [] ]

                Just "spans" ->
                    [ Svg.path [ SA.class "spans", SA.d (String.join " " (List.map span tokens)) ] [] ]

                _ ->
                    []
    in
    Svg.svg
        [ SA.viewBox ("0 0 " ++ String.fromInt compiled.view.width ++ " " ++ String.fromInt compiled.view.height)
        , SA.class "picture-stream"
        ]
        (drawn (Maybe.withDefault [] looking.tokens))


cubic : Float -> List Float -> String
cubic scale token =
    case List.map (\ordinate -> String.fromFloat (scale * ordinate)) token of
        [ ax, ay, bx, by, cx, cy, dx, dy ] ->
            String.join " " [ "M", ax, ay, "C", bx, by, cx, cy, dx, dy ]

        _ ->
            ""


bezier : List Float -> String
bezier token =
    case List.map String.fromFloat token of
        [ ax, ay, bx, by, cx, cy ] ->
            String.join " " [ "M", ax, ay, "Q", bx, by, cx, cy ]

        _ ->
            ""


{-| An edge sample is at a pixel: a dot in it.
-}
sample : List Float -> String
sample token =
    case token of
        x :: y :: _ ->
            String.join " " [ "M", String.fromFloat (toFloat (floor x) + 0.2), String.fromFloat (toFloat (floor y) + 0.2), "h 0.6 v 0.6 h -0.6 z" ]

        _ ->
            ""


{-| A span is so many pixels of a row from where it starts.
-}
span : List Float -> String
span token =
    case token of
        [ x, y, _, length ] ->
            String.join " " [ "M", String.fromFloat (toFloat (floor x)), String.fromFloat (toFloat (floor y) + 0.5), "h", String.fromFloat (max 1 length) ]

        _ ->
            ""



-- WHAT IS SAID UNDER THE PICTURE


{-| How much was painted, and how long it took.
-}
summary : Model -> String
summary model =
    let
        done =
            List.filterMap (\layer -> layer.painted |> Maybe.andThen Result.toMaybe) model.layers

        pixelsPainted =
            List.sum (List.map (\layer -> List.sum (List.filterMap last layer.counts)) done)

        ms =
            List.sum (List.map .ms done)

        whenDone =
            String.join " "
                [ String.fromInt (List.length done)
                , "shapes,"
                , grouped pixelsPainted
                , "pixels painted, in"
                , grouped (round ms)
                , "ms, by"
                , grouped nile
                , "lines of Nile, compiled on this page."
                ]

        -- gezira's and roda's, and the textures this page wrote for the gradients
        nile =
            (model.flags.nile ++ List.filterMap (Maybe.andThen Result.toMaybe >> Maybe.map .textures) [ model.compiled ])
                |> List.map (\source -> List.length (String.lines source))
                |> List.sum
    in
    case List.filterMap failed model.layers of
        why :: _ ->
            why

        [] ->
            if List.length done < List.length model.layers then
                "Painting: " ++ String.fromInt (List.length done) ++ " of " ++ String.fromInt (List.length model.layers) ++ " shapes."

            else
                whenDone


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


{-| The layer the pointer was last over: what it is, and for each painting
of it the stream's way from the file to pixels, with how many tokens there
were at each step. A step can be chosen, to see its tokens on the picture.
-}
chosenLayer : Model -> Scene -> Compiled -> Html Msg
chosenLayer model scene compiled =
    case model.chosen |> Maybe.andThen (\index -> nth index model.layers) of
        Nothing ->
            Html.p [ HA.class "picture-said small" ] [ Html.text "Point at a part of the picture to see how it was painted." ]

        Just layer ->
            let
                counts =
                    case layer.painted of
                        Just (Ok done) ->
                            done.counts

                        _ ->
                            []

                ways =
                    List.map2 Tuple.pair (paintings compiled layer) (counts ++ List.repeat 4 [])
                        |> List.indexedMap (way model.looking)
            in
            Html.div [ HA.class "picture-said" ]
                (Html.p [] [ Html.b [] [ Html.text layer.shape.name ] ]
                    :: ways
                    ++ (case model.looking |> Maybe.andThen (stageLookedAt compiled layer) of
                            Just stage ->
                                [ inNile model compiled stage ]

                            Nothing ->
                                List.filterMap (textureOf scene) (List.filterMap identity [ layer.shape.fill, Maybe.map .paint layer.shape.stroke ])
                       )
                )


way : Maybe Looking -> Int -> ( Painting, List Int ) -> Html Msg
way looking index ( painting, counts ) =
    let
        stages =
            painting.each ++ painting.then_

        amount position =
            nth position counts

        count position =
            amount position |> Maybe.map grouped |> Maybe.withDefault "…"

        -- how much there is, as a bar: each ten times as many tokens is as much more bar
        bar position =
            Html.span
                [ HA.class "amount"
                , HA.style "width" (percent (logBase 10 (toFloat (max 1 (Maybe.withDefault 1 (amount position)))) / 7))
                ]
                []

        step position stage =
            [ Html.span [ HA.class "arrow" ] [ Html.text "→" ]
            , Html.button
                [ HA.attribute "aria-pressed"
                    (if Maybe.map (\now -> ( now.painting, now.stages )) looking == Just ( index, position + 1 ) then
                        "true"

                     else
                        "false"
                    )
                , HE.onClick (Looked index (position + 1))
                ]
                [ Html.text stage.written
                , Html.small [] [ Html.text (count (position + 1) ++ " " ++ stage.gives) ]
                , bar (position + 1)
                ]
            ]
    in
    Html.div [ HA.class "pipeline way" ]
        (Html.span [ HA.class "what" ] [ Html.text painting.what ]
            :: Html.span [ HA.class "starts" ] [ Html.text (count 0 ++ " " ++ painting.starts), bar 0 ]
            :: List.concat (List.indexedMap step stages)
        )


{-| The stage whose stream is being looked at.
-}
stageLookedAt : Compiled -> Layer -> Looking -> Maybe Stage
stageLookedAt compiled layer looking =
    nth looking.painting (paintings compiled layer)
        |> Maybe.andThen (\painting -> nth (looking.stages - 1) (painting.each ++ painting.then_))


{-| What a stage is, in Nile: its definition as gezira, roda or this page
wrote it.
-}
inNile : Model -> Compiled -> Stage -> Html Msg
inNile model compiled stage =
    let
        sources =
            model.flags.nile ++ [ compiled.textures ]

        defined name =
            List.head (List.filterMap (Figure.Source.definition name) sources)
    in
    Figure.Source.view (String.join "\n\n" (List.filterMap defined (Painting.reads stage)))


{-| The Nile this page wrote for a gradient, if that is what a paint is.
-}
textureOf : Scene -> Paint -> Maybe (Html Msg)
textureOf scene paint =
    case paint of
        Graded name ->
            Dict.get name scene.gradients
                |> Maybe.map (\gradient -> Figure.Source.view (Painting.textureInNile name gradient))

        Flat _ ->
            Nothing


{-| A whole number with its thousands marked off.
-}
grouped : Int -> String
grouped number =
    let
        digits =
            String.fromInt number
    in
    if String.length digits <= 3 then
        digits

    else
        grouped (number // 1000) ++ "," ++ String.padLeft 3 '0' (String.fromInt (modBy 1000 number))

port module Page.Machines exposing (main)

{-| One rasterizer, on four machines.

When the page opens, the Nile is compiled here four ways: left as IR, to
be run statement by statement in Elm; to JavaScript; to JavaScript with
WebAssembly inside; and to WGSL passes for the GPU. Each time the curve
moves, each machine is given the same two Béziers. The picture is the
chosen machine's; so is the code beside it; and the page says how far
apart the four pictures are.

Elm cannot run the code it generates, so it asks the page to
(site/host.js), through two ports.

-}

import Browser
import Dict exposing (Dict)
import Figure.Curve as Curve exposing (Curve, Handle)
import Figure.Drag as Drag exposing (Drag)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Figure.Source
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Json.Decode as D
import Json.Encode as E
import Svg exposing (Svg)
import Svg.Attributes as SA
import Umgeni.Compile as Compile exposing (Target(..))
import Umgeni.Gpu.Lower as Lower exposing (Plan)
import Umgeni.Gpu.Sink as Sink
import Umgeni.Gpu.Wire
import Umgeni.Ir as Ir exposing (Process(..))
import Umgeni.Run exposing (Token)
import Umgeni.Wasm



-- ENTRY POINT


port toHost : E.Value -> Cmd msg


port fromHost : (D.Value -> msg) -> Sub msg


main : Program Flags Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , subscriptions =
            \model ->
                Sub.batch
                    [ Sub.map Dragged (Drag.subscriptions model.drag)
                    , fromHost (\said -> D.decodeValue answer said |> Result.withDefault Ignored)
                    ]
        , view = view
        }


init : Flags -> ( Model, Cmd Msg )
init flags =
    askAll
        { made = make flags
        , nile = Figure.Source.between "WindPix" "-- The pixels themselves" (String.join "\n" (List.drop 3 flags.nile))
        , curve = Curve.start
        , drag = Drag.none
        , looking = JavaScript
        , pictures = Dict.empty
        , asked = Dict.empty
        }



-- TYPES


type Machine
    = Interpreter -- the IR, run as it stands, in Elm
    | JavaScript
    | WebAssembly
    | Gpu


{-| The library compiled each way. What cannot be made says why.
-}
type alias Made =
    { ir : Ir.Module
    , javascript : String -- the generated source
    , withWasm : String -- the same, with WebAssembly inside
    , wasmBytes : List Int -- the module for the pipeline shown, to be looked at
    , plan : Result String Plan
    }


type alias Model =
    { made : Result String Made
    , nile : String -- the pipeline's Nile, to read
    , curve : Curve
    , drag : Drag Handle
    , looking : Machine -- whose picture and code are shown
    , pictures : Dict String Picture -- what each machine last made, by its name
    , asked : Dict String Curve -- the curve each machine is working on now, if it is
    }


{-| A machine's answer: each covered pixel, and how long it took (which the
interpreter does not say).
-}
type alias Picture =
    { curve : Curve -- the curve it is a picture of
    , pixels : Result String (List Pixel)
    , ms : Maybe Float
    }


type alias Pixel =
    { x : Int
    , y : Int
    , coverage : Float
    }


type Msg
    = Dragged Curve.Msg
    | Looked Machine
    | Answered String (Result String ( List Pixel, Float )) -- a machine, by name, and what it made
    | Ignored



-- LOGIC


{-| The pipeline every machine runs: curves to pixels.
-}
pipeline : String
pipeline =
    "RasterizePixels"


machines : List Machine
machines =
    [ Interpreter, JavaScript, WebAssembly, Gpu ]


name : Machine -> String
name machine =
    case machine of
        Interpreter ->
            "the IR as it stands"

        JavaScript ->
            "JavaScript"

        WebAssembly ->
            "WebAssembly"

        Gpu ->
            "WGSL, on the GPU"


make : Flags -> Result String Made
make flags =
    let
        compile target =
            Compile.compile { defaults | target = target } flags.mooi flags.nile

        defaults =
            Compile.defaults
    in
    Result.map2
        (\js wasm ->
            { ir = js.ir
            , javascript = js.source
            , withWasm = wasm.source
            , wasmBytes = wasmOf js.ir
            , plan = Lower.lower { extent = [ round Curve.side, round Curve.side ], sink = Sink.coverage, stackCap = Lower.defaultStackCap } js.ir pipeline
            }
        )
        (compile Compile.JavaScript)
        (compile Compile.WebAssembly)


{-| The pipeline's WebAssembly module, byte by byte.
-}
wasmOf : Ir.Module -> List Int
wasmOf ir =
    List.filterMap
        (\process ->
            case process of
                FusedProcess f ->
                    if f.name == pipeline then
                        Ir.inputWidthOf f |> Maybe.map (\width -> (Umgeni.Wasm.compilePipeline f.runs width f.paramWidth).bytes)

                    else
                        Nothing

                _ ->
                    Nothing
        )
        ir.processes
        |> List.head
        |> Maybe.withDefault []


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Dragged dragged ->
            let
                ( curve, drag ) =
                    Curve.update dragged ( model.curve, model.drag )
            in
            askAll { model | curve = curve, drag = drag }

        Looked machine ->
            ( { model | looking = machine }, Cmd.none )

        Answered machine made ->
            case Dict.get machine model.asked of
                Just curve ->
                    askAll
                        { model
                            | asked = Dict.remove machine model.asked
                            , pictures = Dict.insert machine { curve = curve, pixels = Result.map Tuple.first made, ms = Result.toMaybe made |> Maybe.map Tuple.second } model.pictures
                        }

                Nothing ->
                    ( model, Cmd.none )

        Ignored ->
            ( model, Cmd.none )


{-| Every machine set to work on the curve as it now is, unless it is busy
(it will be asked again when it answers) or has done it already.
-}
askAll : Model -> ( Model, Cmd Msg )
askAll model =
    case model.made of
        Err _ ->
            ( model, Cmd.none )

        Ok made ->
            List.foldl
                (\machine ( m, cmds ) ->
                    let
                        key =
                            name machine

                        done =
                            Maybe.map .curve (Dict.get key m.pictures) == Just m.curve
                    in
                    if done || Dict.member key m.asked then
                        ( m, cmds )

                    else
                        case machine of
                            Interpreter ->
                                -- Elm runs this one itself, and at once
                                ( { m | pictures = Dict.insert key { curve = m.curve, pixels = interpreted made.ir m.curve, ms = Nothing } m.pictures }, cmds )

                            _ ->
                                case request made machine m.curve of
                                    Ok asking ->
                                        ( { m | asked = Dict.insert key m.curve m.asked }, toHost asking :: cmds )

                                    Err why ->
                                        ( { m | pictures = Dict.insert key { curve = m.curve, pixels = Err why, ms = Nothing } m.pictures }, cmds )
                )
                ( model, [] )
                machines
                |> Tuple.mapSecond Cmd.batch


interpreted : Ir.Module -> Curve -> Result String (List Pixel)
interpreted ir curve =
    Umgeni.Run.run ir pipeline [] (Curve.beziers curve)
        |> Result.map (List.filterMap point)


{-| How far apart the machines' pictures of this curve are: the largest
difference in any pixel's coverage, between any machine and the first.
Nothing, until every machine has answered for this curve.
-}
apart : Model -> Maybe Float
apart model =
    let
        pictures =
            List.filterMap
                (\machine ->
                    Dict.get (name machine) model.pictures
                        |> Maybe.andThen
                            (\picture ->
                                if picture.curve == model.curve then
                                    Result.toMaybe picture.pixels

                                else
                                    Nothing
                            )
                )
                machines

        byPlace pixels =
            Dict.fromList (List.map (\p -> ( ( p.x, p.y ), p.coverage )) (List.filter (\p -> p.coverage > 0) pixels))

        difference a b =
            Dict.merge (\_ c worst -> max worst c) (\_ c d worst -> max worst (abs (c - d))) (\_ d worst -> max worst d) (byPlace a) (byPlace b) 0
    in
    case pictures of
        first :: others ->
            if List.length pictures == List.length machines then
                Just (List.foldl (\other worst -> max worst (difference first other)) 0 others)

            else
                Nothing

        [] ->
            Nothing



-- VIEW


view : Model -> Html Msg
view model =
    case model.made of
        Err why ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        Ok made ->
            Html.div []
                [ Html.div [ HA.class "choices" ] (List.map (choice model) machines)
                , Html.div [ HA.class "beside" ]
                    [ Html.figure []
                        [ Svg.svg [ SA.class "pixels", SA.viewBox ("0 0 " ++ String.fromFloat Curve.side ++ " " ++ String.fromFloat Curve.side) ]
                            (shown model ++ [ Curve.grid, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ])
                        , Html.figcaption [] (caption model)
                        ]
                    , if model.looking == Interpreter then
                        Figure.Source.view model.nile

                      else
                        Figure.Source.plain (code made model.looking)
                    ]
                ]


choice : Model -> Machine -> Html Msg
choice model machine =
    Html.button
        [ HA.attribute "aria-pressed"
            (if machine == model.looking then
                "true"

             else
                "false"
            )
        , HE.onClick (Looked machine)
        ]
        [ Html.text
            (name machine
                ++ (case Dict.get (name machine) model.pictures |> Maybe.andThen .ms of
                        Just ms ->
                            " · " ++ decimal 2 ms ++ " ms"

                        Nothing ->
                            ""
                   )
            )
        ]


{-| The chosen machine's picture.
-}
shown : Model -> List (Svg msg)
shown model =
    case Dict.get (name model.looking) model.pictures |> Maybe.map .pixels of
        Just (Ok pixels) ->
            List.map
                (\p ->
                    Svg.rect
                        [ SA.class "covered"
                        , SA.x (String.fromInt p.x)
                        , SA.y (String.fromInt p.y)
                        , SA.width "1"
                        , SA.height "1"
                        , SA.fillOpacity (String.fromFloat (min 1 p.coverage))
                        ]
                        []
                )
                pixels

        _ ->
            []


caption : Model -> List (Html msg)
caption model =
    case Dict.get (name model.looking) model.pictures |> Maybe.map .pixels of
        Just (Err why) ->
            [ Html.span [ HA.class "error" ] [ Html.text ("Not on this machine: " ++ why ++ ".") ] ]

        _ ->
            case apart model of
                Just difference ->
                    [ Html.text "All four have drawn this curve. The most any pixel differs between them is "
                    , Html.b [] [ Html.text (decimal 6 difference) ]
                    , Html.text " of full cover."
                    ]

                Nothing ->
                    [ Html.text "Drawing…" ]


{-| What the chosen machine is given to run.
-}
code : Made -> Machine -> String
code made machine =
    case machine of
        Interpreter ->
            ""

        JavaScript ->
            Figure.Source.between ("R[\"" ++ pipeline ++ "\"]") "R[\"" made.javascript

        WebAssembly ->
            hex made.wasmBytes

        Gpu ->
            case made.plan of
                Ok plan ->
                    String.join "\n\n" (List.map (\pass -> "// pass: " ++ pass.name ++ "\n" ++ pass.wgsl) plan.passes)

                Err why ->
                    "// The GPU does not take this pipeline: " ++ why


{-| A module's first bytes, sixteen to a line, and how many there are.
-}
hex : List Int -> String
hex bytes =
    let
        shownLines =
            28

        byte b =
            String.padLeft 2 '0' (toHex b)

        line start =
            String.padLeft 6 '0' (toHex start) ++ "  " ++ String.join " " (List.map byte (List.take 16 (List.drop start bytes)))
    in
    String.join "\n"
        (("-- a WebAssembly module, " ++ String.fromInt (List.length bytes) ++ " bytes; its first " ++ String.fromInt (shownLines * 16) ++ ":")
            :: ""
            :: List.map (\i -> line (i * 16)) (List.range 0 (shownLines - 1))
        )


toHex : Int -> String
toHex n =
    let
        digit d =
            String.slice d (d + 1) "0123456789abcdef"
    in
    if n < 16 then
        digit n

    else
        toHex (n // 16) ++ digit (modBy 16 n)



-- DECODE / ENCODE


{-| What the page is asked, for a machine that is not Elm.
-}
request : Made -> Machine -> Curve -> Result String E.Value
request made machine curve =
    let
        input =
            E.list (E.list E.float) (Curve.beziers curve)

        run source =
            E.object
                [ ( "ask", E.string "run" )
                , ( "id", E.string (name machine) )
                , ( "source", E.string source )
                , ( "process", E.string pipeline )
                , ( "params", E.list E.float [] )
                , ( "input", input )
                , ( "repeats", E.int 20 )
                ]
    in
    case machine of
        JavaScript ->
            Ok (run made.javascript)

        WebAssembly ->
            Ok (run made.withWasm)

        Gpu ->
            made.plan
                |> Result.map
                    (\plan ->
                        E.object
                            [ ( "ask", E.string "gpu" )
                            , ( "id", E.string (name machine) )
                            , ( "plan", Umgeni.Gpu.Wire.plan plan )
                            , ( "params", E.list E.float [] )
                            , ( "input", input )
                            ]
                    )

        Interpreter ->
            Err "Elm runs this one itself"


{-| What the page answers: tokens from a run on the CPU, or a grid of
coverage from the GPU, with the time; or why not.
-}
answer : D.Decoder Msg
answer =
    D.map2 Answered
        (D.field "id" D.string)
        (D.oneOf
            [ D.map Err (D.field "error" D.string)
            , D.map2 (\tokens ms -> Ok ( List.filterMap point tokens, ms )) (D.field "output" (D.list (D.list D.float))) (D.field "ms" D.float)
            , D.map2 (\coverage ms -> Ok ( grid coverage, ms )) (D.field "coverage" (D.list D.float)) (D.field "ms" D.float)
            ]
        )


{-| A CoveragePoint token: x, y, c, 1 - c. Its pixel is the one (x, y) is in.
-}
point : Token -> Maybe Pixel
point token =
    case token of
        [ x, y, coverage, _ ] ->
            Just (Pixel (floor x) (floor y) coverage)

        _ ->
            Nothing


{-| The GPU's grid, row by row: the pixels it covered.
-}
grid : List Float -> List Pixel
grid coverage =
    let
        width =
            round Curve.side
    in
    List.indexedMap (\i c -> Pixel (modBy width i) (i // width) c) coverage
        |> List.filter (\p -> p.coverage > 0)

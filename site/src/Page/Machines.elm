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
import Figure.Choice as Choice
import Figure.Curve as Curve exposing (Curve, Handle)
import Figure.Drag as Drag exposing (Drag)
import Figure.Library exposing (Flags)
import Figure.Number exposing (decimal)
import Figure.Source
import Html exposing (Html)
import Html.Attributes as HA
import Json.Decode as D
import Json.Encode as E
import Svg exposing (Svg)
import Umgeni.Compile as Compile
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
        , looking = Hosted JavaScript
        , work = List.map (\machine -> { machine = machine, picture = Nothing, busyWith = Nothing }) machines
        }



-- TYPES


{-| The interpreter runs the IR as it stands, here in Elm. The others run
code Elm has generated and cannot run, so the page runs it.
-}
type Machine
    = Interpreter
    | Hosted Hosted


type Hosted
    = JavaScript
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
    , work : List Work -- each machine's
    }


{-| A machine's work: the last picture it made, and the curve it is working
on now, if it is. (The interpreter never is: it answers at once.)
-}
type alias Work =
    { machine : Machine
    , picture : Maybe Picture
    , busyWith : Maybe Curve
    }


{-| What a machine made of a curve: each covered pixel, or why there are
none; and how long it took (which the interpreter does not say).
-}
type alias Picture =
    { curve : Curve
    , pixels : Result String (List Pixel)
    , ms : Maybe Float
    }


type alias Pixel =
    { x : Int
    , y : Int
    , coverage : Float
    }


{-| What the page says a hosted machine made: the pixels, and the time.
-}
type alias Drawing =
    { pixels : List Pixel
    , ms : Float
    }


type Msg
    = Dragged Curve.Msg
    | Looked Machine
    | Answered Hosted (Result String Drawing)
    | Ignored



-- LOGIC


{-| The pipeline every machine runs: curves to pixels.
-}
pipeline : String
pipeline =
    "RasterizePixels"


machines : List Machine
machines =
    [ Interpreter, Hosted JavaScript, Hosted WebAssembly, Hosted Gpu ]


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
    case Figure.Library.process pipeline ir of
        Just (FusedProcess fused) ->
            Ir.inputWidthOf fused
                |> Maybe.map (\width -> (Umgeni.Wasm.compilePipeline fused.runs width fused.paramWidth).bytes)
                |> Maybe.withDefault []

        _ ->
            []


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

        Answered hosted said ->
            askAll { model | work = List.map (answered hosted said) model.work }

        Ignored ->
            ( model, Cmd.none )


{-| Every machine set to work on the curve as it now is.
-}
askAll : Model -> ( Model, Cmd Msg )
askAll model =
    case model.made of
        Err _ ->
            ( model, Cmd.none )

        Ok made ->
            let
                ( work, asking ) =
                    List.unzip (List.map (ask made model.curve) model.work)
            in
            -- Elm sends a batch to a port last first. Turned round, the page is asked in the machines' order.
            ( { model | work = work }, Cmd.batch (List.reverse asking) )


{-| A machine set to work on a curve, unless it is busy (it will be asked
again when it answers) or its picture is of that curve already. The
interpreter answers at once.
-}
ask : Made -> Curve -> Work -> ( Work, Cmd Msg )
ask made curve work =
    if work.busyWith /= Nothing || Maybe.map .curve work.picture == Just curve then
        ( work, Cmd.none )

    else
        case work.machine of
            Interpreter ->
                ( { work | picture = Just { curve = curve, pixels = interpreted made.ir curve, ms = Nothing } }, Cmd.none )

            Hosted hosted ->
                askThePage made hosted curve work


{-| The page asked to run a hosted machine. If what it would run could not
be made, the reason is the machine's picture.
-}
askThePage : Made -> Hosted -> Curve -> Work -> ( Work, Cmd Msg )
askThePage made hosted curve work =
    case request made hosted curve of
        Ok asking ->
            ( { work | busyWith = Just curve }, toHost asking )

        Err why ->
            ( { work | picture = Just { curve = curve, pixels = Err why, ms = Nothing } }, Cmd.none )


interpreted : Ir.Module -> Curve -> Result String (List Pixel)
interpreted ir curve =
    Umgeni.Run.run ir pipeline [] (Curve.beziers curve)
        |> Result.map (List.filterMap point)


{-| A hosted machine's work once the page has answered for it: a picture of
the curve it was busy with.
-}
answered : Hosted -> Result String Drawing -> Work -> Work
answered hosted said work =
    case ( work.machine == Hosted hosted, work.busyWith ) of
        ( True, Just curve ) ->
            { work
                | busyWith = Nothing
                , picture = Just { curve = curve, pixels = Result.map .pixels said, ms = Result.toMaybe said |> Maybe.map .ms }
            }

        _ ->
            work


{-| How far apart the machines' pictures of this curve are: the largest
difference in any pixel's coverage, between any machine and the first.
Nothing, until every machine has answered for this curve.
-}
apart : Model -> Maybe Float
apart model =
    let
        drawn =
            List.filterMap (pixelsOf model.curve) model.work
    in
    case drawn of
        first :: others ->
            if List.length drawn == List.length model.work then
                Just (List.foldl (\other worst -> max worst (difference first other)) 0 others)

            else
                Nothing

        [] ->
            Nothing


{-| The pixels a machine covered, if its picture is of this curve.
-}
pixelsOf : Curve -> Work -> Maybe (List Pixel)
pixelsOf curve work =
    case work.picture of
        Just picture ->
            if picture.curve == curve then
                Result.toMaybe picture.pixels

            else
                Nothing

        Nothing ->
            Nothing


{-| The largest difference in any pixel's coverage between two pictures. A
pixel that only one of them has is not covered in the other.
-}
difference : List Pixel -> List Pixel -> Float
difference one other =
    Dict.merge
        (\_ c worst -> max worst c)
        (\_ c d worst -> max worst (abs (c - d)))
        (\_ d worst -> max worst d)
        (coverageByPlace one)
        (coverageByPlace other)
        0


coverageByPlace : List Pixel -> Dict ( Int, Int ) Float
coverageByPlace pixels =
    Dict.fromList (List.map (\p -> ( ( p.x, p.y ), p.coverage )) (List.filter (\p -> p.coverage > 0) pixels))



-- VIEW


view : Model -> Html Msg
view model =
    case model.made of
        Err why ->
            Html.p [ HA.class "error" ] [ Html.text why ]

        Ok made ->
            Html.div []
                [ Html.div [ HA.class "choices" ] (List.map (choice model.looking) model.work)
                , Html.div [ HA.class "beside" ]
                    [ Html.figure []
                        [ Curve.picture (shown model ++ [ Curve.grid, Curve.outline model.curve, Svg.map Dragged (Curve.handles model.curve) ])
                        , Html.figcaption [] (caption model)
                        ]
                    , case model.looking of
                        Interpreter ->
                            Figure.Source.view model.nile

                        Hosted hosted ->
                            Figure.Source.plain (code made hosted)
                    ]
                ]


{-| A machine to choose, with how long its last picture took.
-}
choice : Machine -> Work -> Html Msg
choice looking work =
    let
        took =
            case work.picture |> Maybe.andThen .ms of
                Just ms ->
                    " · " ++ decimal 2 ms ++ " ms"

                Nothing ->
                    ""
    in
    Choice.button { chosen = work.machine == looking, choose = Looked work.machine } (label work.machine ++ took)


label : Machine -> String
label machine =
    case machine of
        Interpreter ->
            "the IR as it stands"

        Hosted JavaScript ->
            "JavaScript"

        Hosted WebAssembly ->
            "WebAssembly"

        Hosted Gpu ->
            "WGSL, on the GPU"


{-| The chosen machine's last picture, if it has made one.
-}
chosen : Model -> Maybe Picture
chosen model =
    List.filter (\work -> work.machine == model.looking) model.work
        |> List.head
        |> Maybe.andThen .picture


shown : Model -> List (Svg msg)
shown model =
    case Maybe.map .pixels (chosen model) of
        Just (Ok pixels) ->
            List.map (\p -> Curve.pixel Curve.Covered ( p.x, p.y ) (min 1 p.coverage)) pixels

        _ ->
            []


caption : Model -> List (Html msg)
caption model =
    case Maybe.map .pixels (chosen model) of
        Just (Err why) ->
            [ Html.span [ HA.class "error" ] [ Html.text ("Not on this machine: " ++ why ++ ".") ] ]

        _ ->
            case apart model of
                Just furthest ->
                    [ Html.text "All four have drawn this curve. The most any pixel differs between them is "
                    , Html.b [] [ Html.text (decimal 6 furthest) ]
                    , Html.text " of full cover."
                    ]

                Nothing ->
                    [ Html.text "Drawing…" ]


{-| What a hosted machine is given to run.
-}
code : Made -> Hosted -> String
code made hosted =
    case hosted of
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


{-| What the page is asked, for a hosted machine to draw a curve; or why
there is nothing to ask it to run.
-}
request : Made -> Hosted -> Curve -> Result String E.Value
request made hosted curve =
    case hosted of
        JavaScript ->
            Ok (toRun hosted made.javascript curve)

        WebAssembly ->
            Ok (toRun hosted made.withWasm curve)

        Gpu ->
            Result.map (\plan -> toRender plan curve) made.plan


{-| Generated JavaScript, to be run over the curve some times and timed.
-}
toRun : Hosted -> String -> Curve -> E.Value
toRun hosted source curve =
    E.object
        [ ( "ask", E.string "run" )
        , ( "id", E.string (idOf hosted) )
        , ( "source", E.string source )
        , ( "process", E.string pipeline )
        , ( "params", E.list E.float [] )
        , ( "input", E.list (E.list E.float) (Curve.beziers curve) )
        , ( "repeats", E.int 20 )
        ]


{-| A plan for the GPU, to be rendered for the curve.
-}
toRender : Plan -> Curve -> E.Value
toRender plan curve =
    E.object
        [ ( "ask", E.string "gpu" )
        , ( "id", E.string (idOf Gpu) )
        , ( "plan", Umgeni.Gpu.Wire.plan plan )
        , ( "params", E.list E.float [] )
        , ( "input", E.list (E.list E.float) (Curve.beziers curve) )
        ]


{-| What the page answers: whose answer it is, and the drawing, or why
there is none.
-}
answer : D.Decoder Msg
answer =
    D.map2 Answered
        (D.field "id" (D.andThen whoseId D.string))
        (D.oneOf
            [ D.map Err (D.field "error" D.string)
            , D.map Ok drawing
            ]
        )


{-| Tokens from a run on the CPU, or a grid of coverage from the GPU; and
the time.
-}
drawing : D.Decoder Drawing
drawing =
    D.map2 Drawing
        (D.oneOf
            [ D.map (List.filterMap point) (D.field "output" (D.list (D.list D.float)))
            , D.map grid (D.field "coverage" (D.list D.float))
            ]
        )
        (D.field "ms" D.float)


{-| A hosted machine's name on the wire. The page sends it back with the
answer.
-}
idOf : Hosted -> String
idOf hosted =
    case hosted of
        JavaScript ->
            "javascript"

        WebAssembly ->
            "webassembly"

        Gpu ->
            "gpu"


whoseId : String -> D.Decoder Hosted
whoseId id =
    case id of
        "javascript" ->
            D.succeed JavaScript

        "webassembly" ->
            D.succeed WebAssembly

        "gpu" ->
            D.succeed Gpu

        _ ->
            D.fail ("no machine is called " ++ id)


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

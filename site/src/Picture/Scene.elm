module Picture.Scene exposing (Cap(..), Color, Gradient, Join(..), Outline(..), Paint(..), Point, Reach(..), Scene, Shape, Stroke, Words, read)

{-| A picture as an SVG file says it, read into what the page draws: a
list of shapes, back to front, each an outline with a paint for its inside
and perhaps a line along its edge.

This is a small part of SVG. A shape is a `path`, `circle`, `ellipse`,
`rect`, `line` or one line of `text`; a paint is a colour written `#rrggbb`
or a gradient in the drawing's own units; nothing is grouped or transformed.

-}

import Dict exposing (Dict)
import Picture.Path as Path exposing (Command)
import Picture.Xml as Xml


type alias Scene =
    { title : String -- what the picture is of
    , width : Float
    , height : Float
    , gradients : Dict String Gradient -- by the name the shapes use
    , shapes : List Shape -- back to front
    , definitions : List Xml.Node -- the gradients as the file writes them, for the browser
    }


type alias Shape =
    { name : String -- what a person would call it: its <title>
    , outline : Outline
    , fill : Maybe Paint
    , stroke : Maybe Stroke
    , written : Xml.Node -- as the file writes it, for the browser to draw
    }


type Outline
    = Path (List Command)
    | Text Words


{-| One line of text, its baseline starting at a point.
-}
type alias Words =
    { at : Point
    , size : Float
    , text : String
    }


type Paint
    = Flat Color
    | Graded String -- by a gradient of this name


type alias Stroke =
    { paint : Paint
    , width : Float
    , join : Join
    , cap : Cap
    }


type Join
    = MiterJoin
    | RoundJoin


type Cap
    = ButtCap
    | RoundCap
    | SquareCap


{-| Each part from 0 to 1, and the colours not multiplied by the alpha.
-}
type alias Color =
    { alpha : Float
    , red : Float
    , green : Float
    , blue : Float
    }


type alias Point =
    { x : Float
    , y : Float
    }


{-| Colours at stops along a reach, each stop a share of the way from 0 to 1.
-}
type alias Gradient =
    { reach : Reach
    , stops : List ( Float, Color )
    }


type Reach
    = Along Point Point -- from one point to another
    | Around Point Float -- out from a centre to a radius



-- READING


read : String -> Result String Scene
read source =
    Xml.read source |> Result.andThen scene


scene : Xml.Node -> Result String Scene
scene root =
    let
        inside =
            Xml.elements root

        definitions =
            List.filter (\( name, _ ) -> name == "defs") inside
                |> List.concatMap (\( _, defs ) -> Xml.elements defs)

        drawn =
            List.filter (\( name, _ ) -> not (List.member name [ "defs", "title", "desc", "style" ])) inside
    in
    case Xml.attribute "viewBox" root |> Maybe.map Path.numbers of
        Just [ _, _, width, height ] ->
            Result.map2
                (\gradients shapes ->
                    { title = titleOf "a picture" root
                    , width = width
                    , height = height
                    , gradients = Dict.fromList gradients
                    , shapes = shapes
                    , definitions = List.map Tuple.second definitions
                    }
                )
                (each gradient definitions)
                (each shape drawn)
                |> Result.andThen paintsDefined

        _ ->
            Err "the drawing does not say its size (a viewBox of four numbers)"


each : (a -> Result String b) -> List a -> Result String (List b)
each readOne items =
    List.foldr (\item rest -> Result.map2 (::) (readOne item) rest) (Ok []) items


{-| A shape painted with a gradient the file does not define is a mistake
in the file.
-}
paintsDefined : Scene -> Result String Scene
paintsDefined picture =
    let
        graded with =
            case with of
                Graded name ->
                    Just name

                Flat _ ->
                    Nothing

        undefinedIn drawn =
            List.filterMap identity [ drawn.fill, Maybe.map .paint drawn.stroke ]
                |> List.filterMap graded
                |> List.filter (\name -> not (Dict.member name picture.gradients))
                |> List.map (\name -> drawn.name ++ " is painted with a gradient the file does not have, '" ++ name ++ "'")
    in
    case List.concatMap undefinedIn picture.shapes of
        why :: _ ->
            Err why

        [] ->
            Ok picture


{-| The attributes this page reads as numbers must be plain numbers: not
`26px`, not `50%`.
-}
plainNumbers : Xml.Node -> Result String ()
plainNumbers node =
    let
        notANumber name =
            case Xml.attribute name node of
                Just written ->
                    if String.toFloat written == Nothing then
                        Just ("this page reads plain numbers, not " ++ name ++ "=\"" ++ written ++ "\"")

                    else
                        Nothing

                Nothing ->
                    Nothing
    in
    case List.filterMap notANumber [ "x", "y", "cx", "cy", "r", "rx", "ry", "x1", "y1", "x2", "y2", "width", "height", "font-size", "stroke-width", "fill-opacity", "stroke-opacity", "offset", "stop-opacity" ] of
        why :: _ ->
            Err why

        [] ->
            Ok ()



-- SHAPES


shape : ( String, Xml.Node ) -> Result String Shape
shape ( kind, node ) =
    plainNumbers node
        |> Result.andThen
            (\_ ->
                Result.map3
                    (\drawn fill stroke -> { name = titleOf kind node, outline = drawn, fill = fill, stroke = stroke, written = node })
                    (outline kind node)
                    (paint "fill" (Just "#000000") node)
                    (edge node)
            )
        |> Result.andThen strokeable


{-| A line along an edge is drawn a stretch at a time, so each stretch of
its path must say where it starts. Text has no line round it here.
-}
strokeable : Shape -> Result String Shape
strokeable drawn =
    case ( drawn.outline, drawn.stroke ) of
        ( Text _, Just _ ) ->
            Err (drawn.name ++ ": this page does not draw a line round text")

        ( Path commands, Just _ ) ->
            if Path.startsWhereToldTo commands then
                Ok drawn

            else
                Err (drawn.name ++ ": a path with a line along it must start each of its stretches with M")

        _ ->
            Ok drawn


{-| What an element's `<title>` says it is, if it has one.
-}
titleOf : String -> Xml.Node -> String
titleOf untitled node =
    List.filter (\( name, _ ) -> name == "title") (Xml.elements node)
        |> List.head
        |> Maybe.map (\( _, titled ) -> String.trim (Xml.words titled))
        |> Maybe.withDefault untitled


outline : String -> Xml.Node -> Result String Outline
outline kind node =
    let
        number name =
            Xml.attribute name node |> Maybe.andThen String.toFloat |> Maybe.withDefault 0
    in
    case kind of
        "path" ->
            Path.read (Xml.attribute "d" node |> Maybe.withDefault "") |> Result.map Path

        "circle" ->
            Ok (Path (Path.ellipse (number "cx") (number "cy") (number "r") (number "r")))

        "ellipse" ->
            Ok (Path (Path.ellipse (number "cx") (number "cy") (number "rx") (number "ry")))

        "rect" ->
            Ok (Path (Path.rectangle (number "x") (number "y") (number "width") (number "height")))

        "line" ->
            Ok (Path (Path.line (number "x1") (number "y1") (number "x2") (number "y2")))

        "text" ->
            Ok (Text { at = Point (number "x") (number "y"), size = number "font-size", text = String.trim (Xml.words node) })

        _ ->
            Err ("this page does not draw a <" ++ kind ++ ">")


{-| The line along a shape's edge, if it has one.
-}
edge : Xml.Node -> Result String (Maybe Stroke)
edge node =
    let
        said name =
            Xml.attribute name node

        join =
            if said "stroke-linejoin" == Just "round" then
                RoundJoin

            else
                MiterJoin

        cap =
            case said "stroke-linecap" of
                Just "round" ->
                    RoundCap

                Just "square" ->
                    SquareCap

                _ ->
                    ButtCap

        width =
            said "stroke-width" |> Maybe.andThen String.toFloat |> Maybe.withDefault 1
    in
    paint "stroke" Nothing node
        |> Result.map (Maybe.map (\with -> { paint = with, width = width, join = join, cap = cap }))


{-| What a shape's inside or its edge is painted with: `fill` or `stroke`.
A colour is as strong as `fill-opacity` or `stroke-opacity` says, if the
file gives one; a gradient's stops say how strong it is themselves.
-}
paint : String -> Maybe String -> Xml.Node -> Result String (Maybe Paint)
paint part unsaid node =
    let
        opacity =
            Xml.attribute (part ++ "-opacity") node |> Maybe.andThen String.toFloat |> Maybe.withDefault 1
    in
    case Xml.attribute part node |> Maybe.map Just |> Maybe.withDefault unsaid of
        Nothing ->
            Ok Nothing

        Just "none" ->
            Ok Nothing

        Just written ->
            if String.startsWith "url(#" written then
                Ok (Just (Graded (String.dropLeft 5 written |> String.dropRight 1)))

            else
                color opacity written |> Result.map (Flat >> Just)


{-| A colour written `#rrggbb` or `#rgb`.
-}
color : Float -> String -> Result String Color
color alpha written =
    let
        digits =
            String.toList (String.toLower (String.dropLeft 1 written))

        part high low =
            toFloat (16 * hex high + hex low) / 255
    in
    if not (List.all Char.isHexDigit digits) then
        Err ("this page reads colours written #rrggbb, not " ++ written)

    else
        case ( String.startsWith "#" written, digits ) of
            ( True, [ r1, r2, g1, g2, b1, b2 ] ) ->
                Ok { alpha = alpha, red = part r1 r2, green = part g1 g2, blue = part b1 b2 }

            ( True, [ r, g, b ] ) ->
                Ok { alpha = alpha, red = part r r, green = part g g, blue = part b b }

            _ ->
                Err ("this page reads colours written #rrggbb, not " ++ written)


hex : Char -> Int
hex digit =
    String.indexes (String.fromChar digit) "0123456789abcdef" |> List.head |> Maybe.withDefault 0



-- GRADIENTS


gradient : ( String, Xml.Node ) -> Result String ( String, Gradient )
gradient ( kind, node ) =
    let
        number name =
            Xml.attribute name node |> Maybe.andThen String.toFloat |> Maybe.withDefault 0

        reach =
            case kind of
                "linearGradient" ->
                    Ok (Along (Point (number "x1") (number "y1")) (Point (number "x2") (number "y2")))

                "radialGradient" ->
                    Ok (Around (Point (number "cx") (number "cy")) (number "r"))

                _ ->
                    Err ("this page does not read a <" ++ kind ++ "> among the definitions")

        called =
            Xml.attribute "id" node |> Maybe.withDefault ""

        stops =
            List.filter (\( inside, _ ) -> inside == "stop") (Xml.elements node)
    in
    if String.filter Char.isAlphaNum called == "" then
        Err "a gradient needs a name (an id) with a letter or a digit in it"

    else if Xml.attribute "gradientUnits" node /= Just "userSpaceOnUse" then
        Err ("the gradient '" ++ called ++ "' must be in the drawing's own units (gradientUnits=\"userSpaceOnUse\")")

    else if List.isEmpty stops then
        Err ("the gradient '" ++ called ++ "' has no stops")

    else
        plainNumbers node
            |> Result.andThen (\_ -> Result.map2 (\along colours -> ( called, { reach = along, stops = colours } )) reach (each stop stops))


stop : ( String, Xml.Node ) -> Result String ( Float, Color )
stop ( _, node ) =
    let
        number name unsaid =
            Xml.attribute name node |> Maybe.andThen String.toFloat |> Maybe.withDefault unsaid
    in
    plainNumbers node
        |> Result.andThen (\_ -> color (number "stop-opacity" 1) (Xml.attribute "stop-color" node |> Maybe.withDefault "#000000"))
        |> Result.map (Tuple.pair (number "offset" 0))

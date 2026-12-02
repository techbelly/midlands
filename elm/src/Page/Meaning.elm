module Page.Meaning exposing (main)

{-| A sum, and four readings of it.

The equations (mooi/examples/arithmetic.mooi) are on the page as text, and
can be changed there. The sum typed beside them is made a tree, and the
tree is read each of the four ways the equations offer: `value`, `program`,
`slope` and `simpler`.

-}

import Browser
import Dict
import Figure.Number exposing (decimal)
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Mooi exposing (Value(..))
import Mooi.Prelude



-- ENTRY POINT


main : Program Flags Model Msg
main =
    Browser.element
        { init = \flags -> ( init flags, Cmd.none )
        , update = \msg model -> ( update msg model, Cmd.none )
        , subscriptions = \_ -> Sub.none
        , view = view
        }


init : Flags -> Model
init flags =
    { equations = String.join "\n" flags.texts
    , sum = "x * x + 3 * x + 1 * 0"
    , x = 5
    }



-- TYPES


{-| The equations, as text: the page fetched them.
-}
type alias Flags =
    { texts : List String
    }


type alias Model =
    { equations : String
    , sum : String
    , x : Float
    }


type Msg
    = EquationsChanged String
    | SumChanged String
    | XChanged String


{-| A sum or product of numbers and x.
-}
type Tree
    = Number Float
    | X
    | Add Tree Tree
    | Mul Tree Tree


{-| What the four readings came to, each as the page will show it.
-}
type alias Readings =
    { value : String
    , program : String
    , slope : String
    , simpler : String
    }



-- LOGIC


update : Msg -> Model -> Model
update msg model =
    case msg of
        EquationsChanged text ->
            { model | equations = text }

        SumChanged text ->
            { model | sum = text }

        XChanged text ->
            { model | x = Maybe.withDefault model.x (String.toFloat text) }


{-| The sum read four ways by the equations as they now stand, or what is
wrong with the sum or with them.
-}
readings : Model -> Result String Readings
readings model =
    Result.map2 Tuple.pair (parse model.sum) (Mooi.load model.equations Mooi.Prelude.prelude)
        |> Result.andThen
            (\( tree, equations ) ->
                let
                    ask name args =
                        (Mooi.global equations name |> Mooi.andThen (\f -> Mooi.call f args)) { host = (), once = Dict.empty }
                            |> Result.map Tuple.first
                            |> Result.mapError (complaint name)

                    e =
                        encode tree
                in
                Result.map4 Readings
                    (ask "value" [ e, Num model.x ] |> Result.map shown)
                    (ask "program" [ e ] |> Result.map shown)
                    (ask "slope" [ e, Num model.x ] |> Result.map slopeShown)
                    (ask "simpler" [ e ] |> Result.andThen (\simple -> ask "program" [ simple ]) |> Result.map shown)
            )


complaint : String -> Mooi.Error -> String
complaint name why =
    case why of
        Mooi.Refused reason ->
            "`" ++ name ++ "` refused: " ++ reason

        Mooi.Broken reason ->
            "`" ++ name ++ "` is broken: " ++ reason


shown : Value s -> String
shown v =
    case v of
        Num n ->
            decimal 2 n |> trimZeros

        Str s ->
            s

        _ ->
            Mooi.describe v


{-| A slope is a pair: the value, and how fast it is changing.
-}
slopeShown : Value s -> String
slopeShown v =
    case v of
        List [ Num _, Num changing ] ->
            trimZeros (decimal 2 changing)

        _ ->
            Mooi.describe v


trimZeros : String -> String
trimZeros text =
    if String.endsWith ".00" text then
        String.dropRight 3 text

    else
        text



-- A SUM AS TEXT, READ
--
--   sum     = product ("+" product)*
--   product = atom ("*" atom)*
--   atom    = number | "x" | "(" sum ")"


parse : String -> Result String Tree
parse text =
    case sum (String.toList (String.filter (\c -> c /= ' ') text)) of
        Ok ( tree, [] ) ->
            Ok tree

        Ok ( _, c :: _ ) ->
            Err ("I did not expect `" ++ String.fromChar c ++ "` there. A sum here is numbers and x, with +, * and brackets.")

        Err why ->
            Err why


type alias Parser =
    List Char -> Result String ( Tree, List Char )


sum : Parser
sum chars =
    product chars |> Result.andThen (more '+' Add product)


product : Parser
product chars =
    atom chars |> Result.andThen (more '*' Mul atom)


{-| As many more operands as there are signs for, joined to what came
before.
-}
more : Char -> (Tree -> Tree -> Tree) -> Parser -> ( Tree, List Char ) -> Result String ( Tree, List Char )
more sign join operand ( left, chars ) =
    case chars of
        c :: rest ->
            if c == sign then
                operand rest |> Result.andThen (\( right, after ) -> more sign join operand ( join left right, after ))

            else
                Ok ( left, chars )

        [] ->
            Ok ( left, chars )


atom : Parser
atom chars =
    case chars of
        'x' :: rest ->
            Ok ( X, rest )

        '(' :: rest ->
            sum rest
                |> Result.andThen
                    (\( inside, after ) ->
                        case after of
                            ')' :: beyond ->
                                Ok ( inside, beyond )

                            _ ->
                                Err "A bracket is not closed."
                    )

        _ ->
            let
                digits =
                    takeWhile (\c -> Char.isDigit c || c == '.') chars
            in
            case String.toFloat (String.fromList digits) of
                Just n ->
                    Ok ( Number n, List.drop (List.length digits) chars )

                Nothing ->
                    Err "A sum here is numbers and x, with +, * and brackets."


takeWhile : (a -> Bool) -> List a -> List a
takeWhile keep items =
    case items of
        first :: rest ->
            if keep first then
                first :: takeWhile keep rest

            else
                []

        [] ->
            []



-- VIEW


view : Model -> Html Msg
view model =
    Html.div [ HA.class "beside sum-first" ]
        [ Html.textarea
            [ HA.class "source"
            , HA.spellcheck False
            , HA.attribute "aria-label" "The equations"
            , HA.value model.equations
            , HE.onInput EquationsChanged
            ]
            []
        , Html.div [ HA.class "readings" ]
            ([ Html.label []
                [ Html.span [] [ Html.text "A sum" ]
                , Html.input [ HA.class "sum", HA.spellcheck False, HA.value model.sum, HE.onInput SumChanged ] []
                ]
             , Html.label []
                [ Html.span [] [ Html.text ("x = " ++ trimZeros (decimal 2 model.x)) ]
                , Html.input [ HA.type_ "range", HA.min "-10", HA.max "10", HA.step "0.5", HA.value (String.fromFloat model.x), HE.onInput XChanged ] []
                ]
             ]
                ++ (case readings model of
                        Ok read ->
                            [ reading "numbers" "its value" read.value
                            , reading "text" "a program" read.program
                            , reading "slopes" "how fast it changes as x does" read.slope
                            , reading "trees" "a simpler sum" read.simpler
                            ]

                        Err why ->
                            [ Html.p [ HA.class "error" ] [ Html.text why ] ]
                   )
            )
        ]


reading : String -> String -> String -> Html msg
reading with what answer =
    Html.div [ HA.class "reading" ]
        [ Html.span [] [ Html.text "read with ", Html.b [] [ Html.text with ], Html.text (": " ++ what) ]
        , Html.output [] [ Html.text answer ]
        ]



-- ENCODE


{-| A tree as the equations take it: each node a record with its kind.
-}
encode : Tree -> Value s
encode tree =
    let
        node kind fields =
            Rec (Dict.fromList (( "kind", Str kind ) :: fields))
    in
    case tree of
        Number n ->
            node "num" [ ( "value", Num n ) ]

        X ->
            node "x" []

        Add left right ->
            node "add" [ ( "left", encode left ), ( "right", encode right ) ]

        Mul left right ->
            node "mul" [ ( "left", encode left ), ( "right", encode right ) ]

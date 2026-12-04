module Picture.Path exposing (Command, ellipse, line, numbers, read, rectangle, startsWhereToldTo, stretches, token)

{-| An outline as SVG writes one: commands, each a letter and its numbers.
This only takes the text apart. What the commands mean is said in Nile
(PathCubics, in svg.nl), which is given them as tokens.
-}


type alias Command =
    { letter : Char -- M L H V C S Z, lower case when its numbers are measured from where the pen is
    , numbers : List Float
    }


{-| A command as the token PathCubics takes: which command, whether it is
relative, and six numbers (those it has no use for are 0).
-}
token : Command -> List Float
token command =
    let
        which =
            String.indexes (String.fromChar (Char.toUpper command.letter)) "MLHVCSZ"
                |> List.head
                |> Maybe.withDefault 0

        relative =
            if Char.isLower command.letter then
                1

            else
                0
    in
    toFloat (which + 1) :: relative :: List.take 6 (command.numbers ++ List.repeat 6 0)


{-| A path's commands, a list for each stretch drawn without lifting the
pen: a stretch starts at each move.
-}
stretches : List Command -> List (List Command)
stretches commands =
    List.foldr
        (\command later ->
            case ( Char.toUpper command.letter == 'M', later ) of
                ( True, current :: before ) ->
                    [] :: (command :: current) :: before

                ( _, current :: before ) ->
                    (command :: current) :: before

                ( _, [] ) ->
                    [ [ command ] ]
        )
        [ [] ]
        commands
        |> List.filter (not << List.isEmpty)


{-| Whether each stretch of a path can be handed over by itself: it can if
it says outright where it starts. A later stretch that starts with `m`, or
goes on after a `Z` with no move, starts from where the one before left
the pen.
-}
startsWhereToldTo : List Command -> Bool
startsWhereToldTo commands =
    let
        later =
            List.drop 1 commands

        afterAClose =
            List.map2 Tuple.pair commands later
                |> List.filter (\( before, _ ) -> Char.toUpper before.letter == 'Z')
                |> List.map Tuple.second
    in
    List.all (\command -> command.letter /= 'm') later
        && List.all (\command -> command.letter == 'M') afterAClose



-- READING


read : String -> Result String (List Command)
read written =
    commandsFrom Nothing (lexemes written)


type Lexeme
    = Letter Char
    | Number Float


{-| How many numbers each command takes.
-}
taking : Char -> Maybe Int
taking letter =
    case Char.toUpper letter of
        'M' ->
            Just 2

        'L' ->
            Just 2

        'H' ->
            Just 1

        'V' ->
            Just 1

        'C' ->
            Just 6

        'S' ->
            Just 4

        'Z' ->
            Just 0

        _ ->
            Nothing


{-| Numbers that follow a command's own are the same command again, except
after a move, where they are lines.
-}
commandsFrom : Maybe Char -> List Lexeme -> Result String (List Command)
commandsFrom last lexed =
    case ( lexed, last ) of
        ( [], _ ) ->
            Ok []

        ( (Letter letter) :: rest, _ ) ->
            commandFrom letter rest

        ( (Number _) :: _, Just 'M' ) ->
            commandFrom 'L' lexed

        ( (Number _) :: _, Just 'Z' ) ->
            Err "numbers follow a Z in a path"

        ( (Number _) :: _, Just 'z' ) ->
            Err "numbers follow a z in a path"

        ( (Number _) :: _, Just 'm' ) ->
            commandFrom 'l' lexed

        ( (Number _) :: _, Just letter ) ->
            commandFrom letter lexed

        ( (Number _) :: _, Nothing ) ->
            Err "a path starts with a number where a command should be"


commandFrom : Char -> List Lexeme -> Result String (List Command)
commandFrom letter rest =
    case taking letter of
        Nothing ->
            Err ("this page does not read the path command " ++ String.fromChar letter)

        Just count ->
            let
                own =
                    List.filterMap number (List.take count rest)
            in
            if List.length own < count then
                Err ("the path command " ++ String.fromChar letter ++ " has too few numbers")

            else
                commandsFrom (Just letter) (List.drop count rest)
                    |> Result.map ((::) { letter = letter, numbers = own })


number : Lexeme -> Maybe Float
number lexeme =
    case lexeme of
        Number value ->
            Just value

        Letter _ ->
            Nothing


{-| The numbers in a text, whatever is between them.
-}
numbers : String -> List Float
numbers written =
    List.filterMap number (lexemes written)


{-| A path's text as letters and numbers. A number ends at a space or a
comma, at a letter, at a sign, and at a second point.
-}
lexemes : String -> List Lexeme
lexemes written =
    let
        step character ( digits, found ) =
            if Char.isDigit character then
                ( digits ++ String.fromChar character, found )

            else if character == '.' && not (String.contains "." digits) then
                ( digits ++ ".", found )

            else if character == '.' then
                ( ".", ended digits found )

            else if character == '-' then
                ( "-", ended digits found )

            else if Char.isAlpha character then
                ( "", Letter character :: ended digits found )

            else
                ( "", ended digits found )

        ended digits found =
            case String.toFloat digits of
                Just value ->
                    Number value :: found

                Nothing ->
                    found

        ( lastDigits, lexed ) =
            String.foldl step ( "", [] ) written
    in
    List.reverse (ended lastDigits lexed)



-- SHAPES THE FILE NAMES, AS PATHS


{-| Four cubics. The number puts each one's two middle points where the
curve comes within a thousandth of the circle.
-}
ellipse : Float -> Float -> Float -> Float -> List Command
ellipse cx cy rx ry =
    let
        kx =
            0.5522847498 * rx

        ky =
            0.5522847498 * ry
    in
    [ Command 'M' [ cx + rx, cy ]
    , Command 'C' [ cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry ]
    , Command 'C' [ cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy ]
    , Command 'C' [ cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry ]
    , Command 'C' [ cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy ]
    , Command 'Z' []
    ]


rectangle : Float -> Float -> Float -> Float -> List Command
rectangle x y width height =
    [ Command 'M' [ x, y ], Command 'H' [ x + width ], Command 'V' [ y + height ], Command 'H' [ x ], Command 'Z' [] ]


line : Float -> Float -> Float -> Float -> List Command
line x1 y1 x2 y2 =
    [ Command 'M' [ x1, y1 ], Command 'L' [ x2, y2 ] ]

module Mooi.Parse exposing (parse)

{-| mooi's text as its definitions. The grammar is written out in
mooi/grammar.ohm, and this reads text the same way: a line that starts at column 0 starts
a definition, `--` starts a comment, a node is a name with `{` hard against
it, and the operators bind in the order ; |> ?? || && comparisons ++ + - \* /
with application tighter than all of them.
-}

import Mooi.Lex as Lex exposing (Token(..))
import Mooi.Notation
import Mooi.Syntax exposing (Clause, Expr(..), FieldInit(..), Lit(..), Pat(..))


-- THE PARSER: each part takes the tokens and gives what it read and the rest


type alias P a =
    List Token -> Result String ( a, List Token )


parse : String -> Result String (List ( String, List Clause ))
parse src =
    Lex.lex src
        |> Result.andThen (Mooi.Notation.expand pattern)
        |> Result.andThen (\ts -> program (dropParagraphs ts) [])


dropParagraphs : List Token -> List Token
dropParagraphs ts =
    case ts of
        Paragraph :: rest ->
            dropParagraphs rest

        _ ->
            ts


program : List Token -> List ( String, List Clause ) -> Result String (List ( String, List Clause ))
program ts done =
    case ts of
        [] ->
            Ok (List.reverse done)

        _ ->
            definition ts
                |> Result.andThen
                    (\( def, rest ) ->
                        case rest of
                            [] ->
                                Ok (List.reverse (def :: done))

                            Paragraph :: more ->
                                program (dropParagraphs more) (def :: done)

                            other :: _ ->
                                Err ("mooi: unexpected " ++ Lex.show other ++ " in the definition of '" ++ Tuple.first def ++ "'")
                    )


keywords : List String
keywords =
    [ "let", "in", "if", "then", "else", "null", "true", "false" ]


literal : String -> Maybe Lit
literal name =
    case name of
        "null" ->
            Just LNull

        "true" ->
            Just (LBool True)

        "false" ->
            Just (LBool False)

        _ ->
            Nothing


definition : P ( String, List Clause )
definition ts =
    case ts of
        (Name name) :: rest ->
            if List.member name keywords then
                Err ("mooi: a definition cannot be named '" ++ name ++ "'")

            else
                patterns rest []
                    |> Result.andThen
                        (\( pats, after ) ->
                            case after of
                                (Sym "=") :: more ->
                                    expr more
                                        |> Result.map (\( body, left ) -> ( ( name, [ { pats = pats, guard = Nothing, body = body } ] ), left ))

                                (Sym "|") :: _ ->
                                    alternatives pats after []
                                        |> Result.map (\( clauses, left ) -> ( ( name, clauses ), left ))

                                _ ->
                                    Err ("mooi: '" ++ name ++ "' has no '=' after its patterns")
                        )

        other :: _ ->
            Err ("mooi: a definition starts with a name, not " ++ Lex.show other)

        [] ->
            Err "mooi: a definition is missing"


alternatives : List Pat -> List Token -> List Clause -> Result String ( List Clause, List Token )
alternatives pats ts done =
    case ts of
        (Sym "|") :: rest ->
            expr rest
                |> Result.andThen
                    (\( guard, after ) ->
                        case after of
                            (Sym "=") :: more ->
                                expr more
                                    |> Result.andThen (\( body, left ) -> alternatives pats left ({ pats = pats, guard = Just guard, body = body } :: done))

                            _ ->
                                Err "mooi: a guard has no '=' after it"
                    )

        _ ->
            Ok ( List.reverse done, ts )



-- PATTERNS


startsPattern : List Token -> Bool
startsPattern ts =
    case ts of
        (Name _) :: _ ->
            True

        (NodeOpen _) :: _ ->
            True

        (Number _) :: _ ->
            True

        (Text _) :: _ ->
            True

        (Sym "[") :: _ ->
            True

        (Sym "(") :: _ ->
            True

        _ ->
            False


patterns : List Token -> List Pat -> Result String ( List Pat, List Token )
patterns ts done =
    if startsPattern ts then
        pattern ts |> Result.andThen (\( p, rest ) -> patterns rest (p :: done))

    else
        Ok ( List.reverse done, ts )


pattern : P Pat
pattern ts =
    case ts of
        (Name name) :: (Sym "@") :: rest ->
            pattern rest |> Result.map (\( p, left ) -> ( PAs name p, left ))

        (NodeOpen name) :: rest ->
            listOf fieldPattern "}" rest |> Result.map (\( fields, left ) -> ( PNode name fields, left ))

        (Sym "[") :: rest ->
            listPattern rest []

        (Name "_") :: rest ->
            Ok ( PWild, rest )

        (Number n) :: rest ->
            Ok ( PLit (LNum n), rest )

        (Text s) :: rest ->
            Ok ( PLit (LStr s), rest )

        (Name name) :: rest ->
            case literal name of
                Just lit ->
                    Ok ( PLit lit, rest )

                Nothing ->
                    if List.member name keywords then
                        Err ("mooi: '" ++ name ++ "' where a pattern should be")

                    else
                        Ok ( PVar name, rest )

        (Sym "(") :: (Sym ")") :: rest ->
            Ok ( PLit LNull, rest )

        (Sym "(") :: rest ->
            pattern rest
                |> Result.andThen
                    (\( p, after ) ->
                        case after of
                            (Sym ")") :: left ->
                                Ok ( p, left )

                            _ ->
                                Err "mooi: a pattern in parentheses is not closed"
                    )

        _ ->
            Err "mooi: a pattern should be here"


fieldPattern : P ( String, Pat )
fieldPattern ts =
    case ts of
        (Name name) :: (Sym ":") :: rest ->
            pattern rest |> Result.map (\( p, left ) -> ( ( name, p ), left ))

        (Name name) :: rest ->
            Ok ( ( name, PVar name ), rest )

        _ ->
            Err "mooi: a field of a node pattern should be here"


listPattern : List Token -> List Pat -> Result String ( Pat, List Token )
listPattern ts done =
    case ts of
        (Sym "]") :: rest ->
            Ok ( PList (List.reverse done) Nothing, rest )

        (Sym "...") :: (Name rest) :: (Sym "]") :: left ->
            Ok ( PList (List.reverse done) (Just rest), left )

        _ ->
            pattern ts
                |> Result.andThen
                    (\( p, after ) ->
                        case after of
                            (Sym ",") :: more ->
                                listPattern more (p :: done)

                            (Sym "]") :: left ->
                                Ok ( PList (List.reverse (p :: done)) Nothing, left )

                            _ ->
                                Err "mooi: a list pattern is not closed"
                    )


{-| Things separated by commas, up to a closing symbol.
-}
listOf : P a -> String -> P (List a)
listOf item close ts =
    case ts of
        (Sym s) :: rest ->
            if s == close then
                Ok ( [], rest )

            else
                listMore item close ts []

        _ ->
            listMore item close ts []


listMore : P a -> String -> List Token -> List a -> Result String ( List a, List Token )
listMore item close ts done =
    item ts
        |> Result.andThen
            (\( x, after ) ->
                case after of
                    (Sym s) :: rest ->
                        if s == "," then
                            listMore item close rest (x :: done)

                        else if s == close then
                            Ok ( List.reverse (x :: done), rest )

                        else
                            Err ("mooi: '" ++ close ++ "' or ',' should be here, not '" ++ s ++ "'")

                    _ ->
                        Err ("mooi: '" ++ close ++ "' is missing")
            )



-- EXPRESSIONS


expr : P Expr
expr ts =
    case ts of
        (Sym "\\") :: rest ->
            patterns rest []
                |> Result.andThen
                    (\( pats, after ) ->
                        case ( pats, after ) of
                            ( _ :: _, (Sym "->") :: more ) ->
                                expr more |> Result.map (\( body, left ) -> ( Lam pats body, left ))

                            _ ->
                                Err "mooi: a lambda is \\patterns -> expression"
                    )

        (Name "let") :: rest ->
            bindings rest []
                |> Result.andThen
                    (\( binds, after ) ->
                        case after of
                            (Name "in") :: more ->
                                expr more |> Result.map (\( body, left ) -> ( Let binds body, left ))

                            _ ->
                                Err "mooi: a let has no 'in'"
                    )

        (Name "if") :: rest ->
            expr rest
                |> Result.andThen
                    (\( c, after ) ->
                        case after of
                            (Name "then") :: more ->
                                expr more
                                    |> Result.andThen
                                        (\( t, afterThen ) ->
                                            case afterThen of
                                                (Name "else") :: last ->
                                                    expr last |> Result.map (\( f, left ) -> ( If c t f, left ))

                                                _ ->
                                                    Err "mooi: an if has no 'else'"
                                        )

                            _ ->
                                Err "mooi: an if has no 'then'"
                    )

        _ ->
            binary levels ts


bindings : List Token -> List ( Pat, Expr ) -> Result String ( List ( Pat, Expr ), List Token )
bindings ts done =
    pattern ts
        |> Result.andThen
            (\( p, after ) ->
                case after of
                    (Sym "=") :: more ->
                        expr more
                            |> Result.andThen
                                (\( value, left ) ->
                                    case left of
                                        (Sym ",") :: next ->
                                            bindings next (( p, value ) :: done)

                                        _ ->
                                            Ok ( List.reverse (( p, value ) :: done), left )
                                )

                    _ ->
                        Err "mooi: a binding has no '='"
            )


{-| The operators, loosest first. A comparison does not chain. `x |> f` is
`f x`, written in the order things happen.
-}
levels : List (List String)
levels =
    [ [ ";" ], [ "|>" ], [ "??" ], [ "||" ], [ "&&" ], [ "==", "!=", "<=", ">=", "<", ">" ], [ "++" ], [ "+", "-" ], [ "*", "/" ] ]


binary : List (List String) -> P Expr
binary tiers ts =
    case tiers of
        [] ->
            application ts

        ops :: tighter ->
            binary tighter ts
                |> Result.andThen
                    (\( left, after ) ->
                        if List.member "==" ops then
                            case after of
                                (Sym s) :: more ->
                                    if List.member s ops then
                                        operand tighter more |> Result.map (\( right, rest ) -> ( Bin s left right, rest ))

                                    else
                                        Ok ( left, after )

                                _ ->
                                    Ok ( left, after )

                        else
                            binaryMore ops tighter left after
                    )


binaryMore : List String -> List (List String) -> Expr -> List Token -> Result String ( Expr, List Token )
binaryMore ops tighter left ts =
    case ts of
        (Sym s) :: more ->
            if List.member s ops then
                operand tighter more |> Result.andThen (\( right, rest ) -> binaryMore ops tighter (joined s left right) rest)

            else
                Ok ( left, ts )

        _ ->
            Ok ( left, ts )


{-| What comes after an operator: something that binds tighter, or a
lambda, a `let` or an `if`, which runs on to the end of the expression.
-}
operand : List (List String) -> P Expr
operand tighter ts =
    case ts of
        (Sym "\\") :: _ ->
            expr ts

        (Name "let") :: _ ->
            expr ts

        (Name "if") :: _ ->
            expr ts

        _ ->
            binary tighter ts


joined : String -> Expr -> Expr -> Expr
joined op left right =
    if op == "|>" then
        App right left

    else
        Bin op left right


startsAtom : List Token -> Bool
startsAtom ts =
    case ts of
        (Name name) :: _ ->
            literal name /= Nothing || not (List.member name keywords)

        (NodeOpen _) :: _ ->
            True

        (Number _) :: _ ->
            True

        (Text _) :: _ ->
            True

        (Sym "(") :: _ ->
            True

        (Sym "[") :: _ ->
            True

        (Sym "{") :: _ ->
            True

        _ ->
            False


application : P Expr
application ts =
    postfix ts |> Result.andThen (\( f, after ) -> applyMore f after)


applyMore : Expr -> List Token -> Result String ( Expr, List Token )
applyMore f ts =
    if startsAtom ts then
        postfix ts |> Result.andThen (\( x, after ) -> applyMore (App f x) after)

    else
        Ok ( f, ts )


postfix : P Expr
postfix ts =
    atom ts |> Result.andThen (\( x, after ) -> fieldsOf x after)


fieldsOf : Expr -> List Token -> Result String ( Expr, List Token )
fieldsOf x ts =
    case ts of
        (Sym ".") :: (Name name) :: rest ->
            fieldsOf (Field x name) rest

        _ ->
            Ok ( x, ts )


atom : P Expr
atom ts =
    case ts of
        (Sym "(") :: (Sym ")") :: rest ->
            -- nothing: what a function that wants no argument is given
            Ok ( Lit LNull, rest )

        (Sym "(") :: rest ->
            expr rest
                |> Result.andThen
                    (\( x, after ) ->
                        case after of
                            (Sym ")") :: left ->
                                Ok ( x, left )

                            _ ->
                                Err "mooi: an expression in parentheses is not closed"
                    )

        (Sym "[") :: rest ->
            listOf expr "]" rest |> Result.map (\( items, left ) -> ( ListOf items, left ))

        (NodeOpen name) :: rest ->
            listOf fieldInit "}" rest |> Result.map (\( inits, left ) -> ( Record (Just name) inits, left ))

        (Sym "{") :: rest ->
            listOf fieldInit "}" rest |> Result.map (\( inits, left ) -> ( Record Nothing inits, left ))

        (Number n) :: rest ->
            Ok ( Lit (LNum n), rest )

        (Text s) :: rest ->
            Ok ( Lit (LStr s), rest )

        (Name name) :: rest ->
            case literal name of
                Just lit ->
                    Ok ( Lit lit, rest )

                Nothing ->
                    if List.member name keywords then
                        Err ("mooi: '" ++ name ++ "' where an expression should be")

                    else
                        Ok ( Var name, rest )

        other :: _ ->
            Err ("mooi: an expression should be here, not " ++ Lex.show other)

        [] ->
            Err "mooi: an expression is missing"


fieldInit : P FieldInit
fieldInit ts =
    case ts of
        (Sym "...") :: rest ->
            expr rest |> Result.map (\( x, left ) -> ( Spread x, left ))

        (Name name) :: (Sym ":") :: rest ->
            expr rest |> Result.map (\( x, left ) -> ( Named name x, left ))

        _ ->
            Err "mooi: a field of a record should be here"

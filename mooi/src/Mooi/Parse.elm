module Mooi.Parse exposing (Definition, parse)

{-| mooi's text as its definitions. The grammar is written out in
mooi/grammar.ohm, and this reads text the same way: a line that starts at
column 0 starts a definition, `--` starts a comment, a node is a name with
`{` hard against it, and the operators bind in the order
; |> ?? || && comparisons ++ + - \* / with application tighter than all of
them.
-}

import Mooi.Lex as Lex exposing (Token(..))
import Mooi.Notation
import Mooi.Syntax exposing (Clause, Expr(..), FieldInit(..), Lit(..), Pat(..))


{-| A name, and the clauses that one place in the text gives it.
-}
type alias Definition =
    { name : String
    , clauses : List Clause
    }


parse : String -> Result String (List Definition)
parse source =
    Lex.lex source
        |> Result.andThen (Mooi.Notation.expand pattern)
        |> Result.andThen (\tokens -> program tokens [])



-- THE PARSER: each part takes the tokens and gives what it read and the rest


type alias P a =
    List Token -> Result String ( a, List Token )


succeed : a -> P a
succeed a tokens =
    Ok ( a, tokens )


map : (a -> b) -> P a -> P b
map f part tokens =
    Result.map (Tuple.mapFirst f) (part tokens)


andThen : (a -> P b) -> P a -> P b
andThen next part tokens =
    case part tokens of
        Ok ( a, rest ) ->
            next a rest

        Err why ->
            Err why


keep : P a -> P (a -> b) -> P b
keep part function =
    function |> andThen (\f -> map f part)


skip : P x -> P a -> P a
skip skipped part =
    part |> andThen (\a -> map (always a) skipped)


{-| This token, or the complaint.
-}
expect : Token -> String -> P ()
expect token complaint tokens =
    if List.head tokens == Just token then
        Ok ( (), List.drop 1 tokens )

    else
        Err complaint



-- DEFINITIONS


program : List Token -> List Definition -> Result String (List Definition)
program tokens done =
    case dropParagraphs tokens of
        [] ->
            Ok (List.reverse done)

        unread ->
            case definition unread of
                Ok ( defined, [] ) ->
                    Ok (List.reverse (defined :: done))

                Ok ( defined, Paragraph :: more ) ->
                    program more (defined :: done)

                Ok ( defined, other :: _ ) ->
                    Err ("mooi: unexpected " ++ Lex.show other ++ " in the definition of '" ++ defined.name ++ "'")

                Err why ->
                    Err why


dropParagraphs : List Token -> List Token
dropParagraphs tokens =
    case tokens of
        Paragraph :: rest ->
            dropParagraphs rest

        _ ->
            tokens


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


definition : P Definition
definition tokens =
    case tokens of
        (Name name) :: rest ->
            if List.member name keywords then
                Err ("mooi: a definition cannot be named '" ++ name ++ "'")

            else
                (patterns |> andThen (clauses name) |> map (Definition name)) rest

        other :: _ ->
            Err ("mooi: a definition starts with a name, not " ++ Lex.show other)

        [] ->
            Err "mooi: a definition is missing"


{-| What comes after a definition's patterns: `= expression`, or
`| condition = expression` for each condition it sets.
-}
clauses : String -> List Pat -> P (List Clause)
clauses name pats tokens =
    case tokens of
        (Sym "|") :: _ ->
            guardedClauses pats tokens

        _ ->
            (succeed (\body -> [ { pats = pats, guard = Nothing, body = body } ])
                |> skip (expect (Sym "=") ("mooi: '" ++ name ++ "' has no '=' after its patterns"))
                |> keep expr
            )
                tokens


guardedClauses : List Pat -> P (List Clause)
guardedClauses pats tokens =
    case tokens of
        (Sym "|") :: rest ->
            (succeed (::) |> keep (guardedClause pats) |> keep (guardedClauses pats)) rest

        _ ->
            Ok ( [], tokens )


guardedClause : List Pat -> P Clause
guardedClause pats =
    succeed (\condition body -> { pats = pats, guard = Just condition, body = body })
        |> keep expr
        |> skip (expect (Sym "=") "mooi: a guard has no '=' after it")
        |> keep expr



-- PATTERNS


startsPattern : List Token -> Bool
startsPattern tokens =
    case tokens of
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


{-| As many patterns as come next.
-}
patterns : P (List Pat)
patterns tokens =
    if startsPattern tokens then
        (succeed (::) |> keep pattern |> keep patterns) tokens

    else
        Ok ( [], tokens )


pattern : P Pat
pattern tokens =
    case tokens of
        (Name name) :: (Sym "@") :: rest ->
            map (PAs name) pattern rest

        (NodeOpen name) :: rest ->
            map (PNode name) (listOf fieldPattern "}") rest

        (Sym "[") :: rest ->
            listPattern rest []

        (Name "_") :: rest ->
            Ok ( PWild, rest )

        (Number n) :: rest ->
            Ok ( PLit (LNum n), rest )

        (Text text) :: rest ->
            Ok ( PLit (LStr text), rest )

        (Name name) :: rest ->
            case ( literal name, List.member name keywords ) of
                ( Just lit, _ ) ->
                    Ok ( PLit lit, rest )

                ( Nothing, True ) ->
                    Err ("mooi: '" ++ name ++ "' where a pattern should be")

                ( Nothing, False ) ->
                    Ok ( PVar name, rest )

        (Sym "(") :: (Sym ")") :: rest ->
            Ok ( PLit LNull, rest )

        (Sym "(") :: rest ->
            (pattern |> skip (expect (Sym ")") "mooi: a pattern in parentheses is not closed")) rest

        _ ->
            Err "mooi: a pattern should be here"


fieldPattern : P ( String, Pat )
fieldPattern tokens =
    case tokens of
        (Name name) :: (Sym ":") :: rest ->
            map (Tuple.pair name) pattern rest

        (Name name) :: rest ->
            Ok ( ( name, PVar name ), rest )

        _ ->
            Err "mooi: a field of a node pattern should be here"


{-| A list pattern after its `[`, given the items read so far, latest
first. It may end by naming the rest of the list: `[first, ...others]`.
-}
listPattern : List Token -> List Pat -> Result String ( Pat, List Token )
listPattern tokens done =
    case tokens of
        (Sym "]") :: rest ->
            Ok ( PList (List.reverse done) Nothing, rest )

        (Sym "...") :: (Name others) :: (Sym "]") :: rest ->
            Ok ( PList (List.reverse done) (Just others), rest )

        _ ->
            case pattern tokens of
                Ok ( item, (Sym ",") :: rest ) ->
                    listPattern rest (item :: done)

                Ok ( item, (Sym "]") :: rest ) ->
                    Ok ( PList (List.reverse (item :: done)) Nothing, rest )

                Ok _ ->
                    Err "mooi: a list pattern is not closed"

                Err why ->
                    Err why


{-| Things separated by commas, up to a closing symbol.
-}
listOf : P a -> String -> P (List a)
listOf item closing tokens =
    if List.head tokens == Just (Sym closing) then
        Ok ( [], List.drop 1 tokens )

    else
        (succeed (::) |> keep item |> keep (listAfterItem item closing)) tokens


listAfterItem : P a -> String -> P (List a)
listAfterItem item closing tokens =
    case tokens of
        (Sym sign) :: rest ->
            if sign == "," then
                (succeed (::) |> keep item |> keep (listAfterItem item closing)) rest

            else if sign == closing then
                Ok ( [], rest )

            else
                Err ("mooi: '" ++ closing ++ "' or ',' should be here, not '" ++ sign ++ "'")

        _ ->
            Err ("mooi: '" ++ closing ++ "' is missing")



-- EXPRESSIONS


expr : P Expr
expr tokens =
    case tokens of
        (Sym "\\") :: rest ->
            lambda rest

        (Name "let") :: rest ->
            letIn rest

        (Name "if") :: rest ->
            ifThenElse rest

        _ ->
            binary levels tokens


lambda : P Expr
lambda tokens =
    case patterns tokens of
        Ok ( (_ :: _) as pats, (Sym "->") :: rest ) ->
            map (Lam pats) expr rest

        Ok _ ->
            Err "mooi: a lambda is \\patterns -> expression"

        Err why ->
            Err why


letIn : P Expr
letIn tokens =
    (succeed Let
        |> keep bindings
        |> skip (expect (Name "in") "mooi: a let has no 'in'")
        |> keep expr
    )
        tokens


bindings : P (List ( Pat, Expr ))
bindings tokens =
    case binding tokens of
        Ok ( first, (Sym ",") :: rest ) ->
            map ((::) first) bindings rest

        Ok ( only, rest ) ->
            Ok ( [ only ], rest )

        Err why ->
            Err why


binding : P ( Pat, Expr )
binding tokens =
    (succeed Tuple.pair
        |> keep pattern
        |> skip (expect (Sym "=") "mooi: a binding has no '='")
        |> keep expr
    )
        tokens


ifThenElse : P Expr
ifThenElse tokens =
    (succeed If
        |> keep expr
        |> skip (expect (Name "then") "mooi: an if has no 'then'")
        |> keep expr
        |> skip (expect (Name "else") "mooi: an if has no 'else'")
        |> keep expr
    )
        tokens


{-| Operators that bind equally. Most chain, to the left: `a - b - c` is
`(a - b) - c`. A comparison does not: it has one operator.
-}
type alias Level =
    { operators : List String
    , chains : Bool
    }


{-| The operators, loosest first. `x |> f` is `f x`, written in the order
things happen.
-}
levels : List Level
levels =
    [ { chains = True, operators = [ ";" ] }
    , { chains = True, operators = [ "|>" ] }
    , { chains = True, operators = [ "??" ] }
    , { chains = True, operators = [ "||" ] }
    , { chains = True, operators = [ "&&" ] }
    , { chains = False, operators = [ "==", "!=", "<=", ">=", "<", ">" ] }
    , { chains = True, operators = [ "++" ] }
    , { chains = True, operators = [ "+", "-" ] }
    , { chains = True, operators = [ "*", "/" ] }
    ]


binary : List Level -> P Expr
binary tiers tokens =
    case tiers of
        [] ->
            application tokens

        level :: tighter ->
            (binary tighter |> andThen (operations level tighter)) tokens


{-| What may follow a left side: an operator of the level and its right
side, and where the level chains, the same again.
-}
operations : Level -> List Level -> Expr -> P Expr
operations level tighter left tokens =
    case tokens of
        (Sym sign) :: rest ->
            if not (List.member sign level.operators) then
                Ok ( left, tokens )

            else if level.chains then
                (operand tighter |> andThen (\right -> operations level tighter (joined sign left right))) rest

            else
                map (joined sign left) (operand tighter) rest

        _ ->
            Ok ( left, tokens )


{-| What comes after an operator: something that binds tighter, or a
lambda, a `let` or an `if`, which runs on to the end of the expression.
-}
operand : List Level -> P Expr
operand tighter tokens =
    case tokens of
        (Sym "\\") :: _ ->
            expr tokens

        (Name "let") :: _ ->
            expr tokens

        (Name "if") :: _ ->
            expr tokens

        _ ->
            binary tighter tokens


joined : String -> Expr -> Expr -> Expr
joined op left right =
    if op == "|>" then
        App right left

    else
        Bin op left right


startsAtom : List Token -> Bool
startsAtom tokens =
    case tokens of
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
application tokens =
    (postfix |> andThen applied) tokens


{-| A function applied to as many arguments as come next.
-}
applied : Expr -> P Expr
applied function tokens =
    if startsAtom tokens then
        (postfix |> andThen (\argument -> applied (App function argument))) tokens

    else
        Ok ( function, tokens )


postfix : P Expr
postfix tokens =
    (atom |> andThen fieldsOf) tokens


fieldsOf : Expr -> P Expr
fieldsOf record tokens =
    case tokens of
        (Sym ".") :: (Name name) :: rest ->
            fieldsOf (Field record name) rest

        _ ->
            Ok ( record, tokens )


atom : P Expr
atom tokens =
    case tokens of
        (Sym "(") :: (Sym ")") :: rest ->
            -- nothing: what a function that wants no argument is given
            Ok ( Lit LNull, rest )

        (Sym "(") :: rest ->
            (expr |> skip (expect (Sym ")") "mooi: an expression in parentheses is not closed")) rest

        (Sym "[") :: rest ->
            map ListOf (listOf expr "]") rest

        (NodeOpen name) :: rest ->
            map (Record (Just name)) (listOf fieldInit "}") rest

        (Sym "{") :: rest ->
            map (Record Nothing) (listOf fieldInit "}") rest

        (Number n) :: rest ->
            Ok ( Lit (LNum n), rest )

        (Text text) :: rest ->
            Ok ( Lit (LStr text), rest )

        (Name name) :: rest ->
            case ( literal name, List.member name keywords ) of
                ( Just lit, _ ) ->
                    Ok ( Lit lit, rest )

                ( Nothing, True ) ->
                    Err ("mooi: '" ++ name ++ "' where an expression should be")

                ( Nothing, False ) ->
                    Ok ( Var name, rest )

        other :: _ ->
            Err ("mooi: an expression should be here, not " ++ Lex.show other)

        [] ->
            Err "mooi: an expression is missing"


fieldInit : P FieldInit
fieldInit tokens =
    case tokens of
        (Sym "...") :: rest ->
            map Spread expr rest

        (Name name) :: (Sym ":") :: rest ->
            map (Named name) expr rest

        _ ->
            Err "mooi: a field of a record should be here"

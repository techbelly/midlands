module Mooi.Parse exposing (Definition, Parsed, parse)

{-| mooi's text as its definitions. The grammar is written out in
mooi/grammar.ohm, and this reads text the same way: a line that starts at
column 0 starts a definition, `--` starts a comment, a node is a name with
`{` hard against it, and the operators bind in the order
; |> ?? || && comparisons ++ + - \* / with application tighter than all of
them.
-}

import Mooi.Lex as Lex exposing (Token(..))
import Mooi.Notation
import Mooi.Syntax exposing (Binding, Clause, Expr(..), FieldInit(..), Lit(..), Pat(..))


{-| A name, and the clauses that one place in the text gives it.
-}
type alias Definition =
    { name : String
    , clauses : List Clause
    }


{-| What a text says: its definitions, and the ways it declared of writing
the language it is about.
-}
type alias Parsed =
    { definitions : List Definition
    , notations : List Mooi.Notation.Notation
    }


parse : String -> Result String Parsed
parse source =
    Lex.lex source
        |> Result.andThen (Mooi.Notation.expand pattern)
        |> Result.andThen
            (\expanded ->
                program expanded.tokens []
                    |> Result.map (\definitions -> { definitions = definitions, notations = expanded.notations })
            )



-- RULES: each takes the tokens and gives what it read and the tokens after


type alias Rule a =
    List Token -> Result String ( a, List Token )


succeed : a -> Rule a
succeed value tokens =
    Ok ( value, tokens )


map : (a -> b) -> Rule a -> Rule b
map function rule tokens =
    Result.map (Tuple.mapFirst function) (rule tokens)


andThen : (a -> Rule b) -> Rule a -> Rule b
andThen next rule tokens =
    case rule tokens of
        Ok ( value, rest ) ->
            next value rest

        Err why ->
            Err why


keep : Rule a -> Rule (a -> b) -> Rule b
keep rule function =
    function |> andThen (\build -> map build rule)


skip : Rule skipped -> Rule a -> Rule a
skip skipped rule =
    rule |> andThen (\value -> map (always value) skipped)


{-| This token, or the complaint.
-}
expect : Token -> String -> Rule ()
expect token complaint tokens =
    if List.head tokens == Just token then
        Ok ( (), List.drop 1 tokens )

    else
        Err complaint



-- WORDS


{-| What a name is, where a value could stand: one of the three literals
that are written as words; a keyword, which cannot stand there; or an
ordinary name, which means what the program says it does.
-}
type Word
    = Literal Lit
    | Keyword
    | Ordinary


word : String -> Word
word name =
    case name of
        "null" ->
            Literal LNull

        "true" ->
            Literal (LBool True)

        "false" ->
            Literal (LBool False)

        _ ->
            if List.member name keywords then
                Keyword

            else
                Ordinary


keywords : List String
keywords =
    [ "let", "in", "if", "then", "else" ]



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


definition : Rule Definition
definition tokens =
    case tokens of
        (Name name) :: rest ->
            if word name == Ordinary then
                (patterns |> andThen (clauses name) |> map (Definition name)) rest

            else
                Err ("mooi: a definition cannot be named '" ++ name ++ "'")

        other :: _ ->
            Err ("mooi: a definition starts with a name, not " ++ Lex.show other)

        [] ->
            Err "mooi: a definition is missing"


{-| What comes after a definition's patterns: `= expression`, or
`| condition = expression` for each condition it sets.
-}
clauses : String -> List Pat -> Rule (List Clause)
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


guardedClauses : List Pat -> Rule (List Clause)
guardedClauses pats tokens =
    case tokens of
        (Sym "|") :: rest ->
            (succeed (::) |> keep (guardedClause pats) |> keep (guardedClauses pats)) rest

        _ ->
            Ok ( [], tokens )


guardedClause : List Pat -> Rule Clause
guardedClause pats =
    succeed (\condition body -> { pats = pats, guard = Just condition, body = body })
        |> keep expr
        |> skip (expect (Sym "=") "mooi: a guard has no '=' after it")
        |> keep expr



-- PATTERNS


{-| Whether a pattern could start here. A keyword could not, and `pattern`
is left to say so.
-}
startsPattern : List Token -> Bool
startsPattern tokens =
    case tokens of
        (Name _) :: _ ->
            True

        first :: _ ->
            opensPatternOrAtom first

        [] ->
            False


{-| What a pattern and an expression can both start with, names apart: a
node, a number, a text, a list, or something in parentheses.
-}
opensPatternOrAtom : Token -> Bool
opensPatternOrAtom token =
    case token of
        NodeOpen _ ->
            True

        Number _ ->
            True

        Text _ ->
            True

        Sym "[" ->
            True

        Sym "(" ->
            True

        _ ->
            False


{-| As many patterns as come next.
-}
patterns : Rule (List Pat)
patterns tokens =
    if startsPattern tokens then
        (succeed (::) |> keep pattern |> keep patterns) tokens

    else
        Ok ( [], tokens )


pattern : Rule Pat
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

        (Number number) :: rest ->
            Ok ( PLit (LNum number), rest )

        (Text text) :: rest ->
            Ok ( PLit (LStr text), rest )

        (Name name) :: rest ->
            case word name of
                Literal lit ->
                    Ok ( PLit lit, rest )

                Keyword ->
                    Err ("mooi: '" ++ name ++ "' where a pattern should be")

                Ordinary ->
                    Ok ( PVar name, rest )

        (Sym "(") :: (Sym ")") :: rest ->
            Ok ( PLit LNull, rest )

        (Sym "(") :: rest ->
            (pattern |> skip (expect (Sym ")") "mooi: a pattern in parentheses is not closed")) rest

        _ ->
            Err "mooi: a pattern should be here"


fieldPattern : Rule ( String, Pat )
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
listOf : Rule a -> String -> Rule (List a)
listOf item closing tokens =
    if List.head tokens == Just (Sym closing) then
        Ok ( [], List.drop 1 tokens )

    else
        (succeed (::) |> keep item |> keep (listAfterItem item closing)) tokens


listAfterItem : Rule a -> String -> Rule (List a)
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


expr : Rule Expr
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


lambda : Rule Expr
lambda tokens =
    case patterns tokens of
        Ok ( (_ :: _) as pats, (Sym "->") :: rest ) ->
            map (Lam pats) expr rest

        Ok _ ->
            Err "mooi: a lambda is \\patterns -> expression"

        Err why ->
            Err why


letIn : Rule Expr
letIn =
    succeed Let
        |> keep bindings
        |> skip (expect (Name "in") "mooi: a let has no 'in'")
        |> keep expr


bindings : Rule (List Binding)
bindings tokens =
    case binding tokens of
        Ok ( first, (Sym ",") :: rest ) ->
            map ((::) first) bindings rest

        Ok ( only, rest ) ->
            Ok ( [ only ], rest )

        Err why ->
            Err why


binding : Rule Binding
binding =
    succeed Binding
        |> keep pattern
        |> skip (expect (Sym "=") "mooi: a binding has no '='")
        |> keep expr


ifThenElse : Rule Expr
ifThenElse =
    succeed If
        |> keep expr
        |> skip (expect (Name "then") "mooi: an if has no 'then'")
        |> keep expr
        |> skip (expect (Name "else") "mooi: an if has no 'else'")
        |> keep expr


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


binary : List Level -> Rule Expr
binary tiers tokens =
    case tiers of
        [] ->
            application tokens

        level :: tighter ->
            (binary tighter |> andThen (operations level tighter)) tokens


{-| What may follow a left side: an operator of the level and its right
side, and where the level chains, the same again.
-}
operations : Level -> List Level -> Expr -> Rule Expr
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
operand : List Level -> Rule Expr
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
            word name /= Keyword

        (Sym "{") :: _ ->
            True

        first :: _ ->
            opensPatternOrAtom first

        [] ->
            False


application : Rule Expr
application =
    postfix |> andThen applied


{-| A function applied to as many arguments as come next.
-}
applied : Expr -> Rule Expr
applied function tokens =
    if startsAtom tokens then
        (postfix |> andThen (\argument -> applied (App function argument))) tokens

    else
        Ok ( function, tokens )


postfix : Rule Expr
postfix =
    atom |> andThen fieldsOf


fieldsOf : Expr -> Rule Expr
fieldsOf record tokens =
    case tokens of
        (Sym ".") :: (Name name) :: rest ->
            fieldsOf (Field record name) rest

        _ ->
            Ok ( record, tokens )


atom : Rule Expr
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

        (Number number) :: rest ->
            Ok ( Lit (LNum number), rest )

        (Text text) :: rest ->
            Ok ( Lit (LStr text), rest )

        (Name name) :: rest ->
            case word name of
                Literal lit ->
                    Ok ( Lit lit, rest )

                Keyword ->
                    Err ("mooi: '" ++ name ++ "' where an expression should be")

                Ordinary ->
                    Ok ( Var name, rest )

        other :: _ ->
            Err ("mooi: an expression should be here, not " ++ Lex.show other)

        [] ->
            Err "mooi: an expression is missing"


fieldInit : Rule FieldInit
fieldInit tokens =
    case tokens of
        (Sym "...") :: rest ->
            map Spread expr rest

        (Name name) :: (Sym ":") :: rest ->
            map (Named name) expr rest

        _ ->
            Err "mooi: a field of a record should be here"

module Nile.Parse exposing (parseProgram)

import Array exposing (Array)
import Nile.Ast as A exposing (Expr(..), Pattern(..), PipelineElem(..), Statement(..), Type(..))
import Nile.Preprocess as Preprocess


type alias Operators =
    { prefix : List String
    , outfix : List Outfix
    }


type alias Outfix =
    { open : String
    , close : String
    }


noOperators : Operators
noOperators =
    { prefix = [], outfix = [] }


{-| What a rule reads from; `lineStarts` has, for each logical line of the text, its line in the source.
-}
type alias Input =
    { text : Array Char
    , operators : Operators
    , lineStarts : List Int
    }


inputFrom : Operators -> Preprocess.Prepared -> Input
inputFrom operators prepared =
    { text = Array.fromList (String.toList prepared.text)
    , operators = operators
    , lineStarts = prepared.lineStarts
    }


{-| A rule: from a place in the text, what it read and where it stopped.
-}
type alias Rule a =
    Input -> Int -> Maybe ( a, Int )


succeed : a -> Rule a
succeed value _ at =
    Just ( value, at )


map : (a -> b) -> Rule a -> Rule b
map function rule input at =
    Maybe.map (Tuple.mapFirst function) (rule input at)


andThen : (a -> Rule b) -> Rule a -> Rule b
andThen next rule input at =
    case rule input at of
        Just ( value, after ) ->
            next value input after

        Nothing ->
            Nothing


keep : Rule a -> Rule (a -> b) -> Rule b
keep rule function input at =
    case function input at of
        Just ( build, after ) ->
            map build rule input after

        Nothing ->
            Nothing


skip : Rule skipped -> Rule a -> Rule a
skip skipped rule input at =
    case rule input at of
        Just ( value, after ) ->
            map (always value) skipped input after

        Nothing ->
            Nothing


oneOf : List (Rule a) -> Rule a
oneOf rules input at =
    case rules of
        [] ->
            Nothing

        rule :: others ->
            case rule input at of
                Nothing ->
                    oneOf others input at

                found ->
                    found


optional : Rule a -> Rule (Maybe a)
optional rule =
    oneOf [ map Just rule, succeed Nothing ]


many : Rule a -> Rule (List a)
many rule input at =
    manyHelp rule input at []


manyHelp : Rule a -> Input -> Int -> List a -> Maybe ( List a, Int )
manyHelp rule input at done =
    case rule input at of
        Just ( value, after ) ->
            if after == at then
                Just ( List.reverse (value :: done), after )

            else
                manyHelp rule input after (value :: done)

        Nothing ->
            Just ( List.reverse done, at )


{-| One or more.
-}
some : Rule a -> Rule (List a)
some rule input at =
    case many rule input at of
        Just ( [], _ ) ->
            Nothing

        found ->
            found


{-| One or more, with a separator between each two.
-}
separatedBy : String -> Rule a -> Rule (List a)
separatedBy separator rule =
    succeed (::)
        |> keep rule
        |> keep (many (succeed identity |> skip (symbol separator) |> keep rule))


{-| One or more between parentheses, with commas between them.
-}
inParentheses : Rule a -> Rule (List a)
inParentheses rule =
    succeed identity |> skip (symbol "(") |> keep (separatedBy "," rule) |> skip (symbol ")")


ignored : Rule a -> Rule ()
ignored rule =
    map (always ()) rule


{-| The character at a place; past the end of the text, the null character.
-}
charAt : Input -> Int -> Char
charAt input at =
    Maybe.withDefault '\u{0000}' (Array.get at input.text)


{-| The first place, from here on, whose character is not of a kind.
-}
past : (Char -> Bool) -> Input -> Int -> Int
past isOfKind input at =
    case Array.get at input.text of
        Just char ->
            if isOfKind char then
                past isOfKind input (at + 1)

            else
                at

        Nothing ->
            at


pastSpaces : Input -> Int -> Int
pastSpaces input at =
    past (\char -> char == ' ' || char == '\t') input at


slice : Input -> Int -> Int -> String
slice input from to =
    String.fromList (Array.toList (Array.slice from to input.text))


{-| Where a text ends, if it is exactly what is here.
-}
exactly : String -> Input -> Int -> Maybe Int
exactly wanted input at =
    exactlyChars (String.toList wanted) input at


exactlyChars : List Char -> Input -> Int -> Maybe Int
exactlyChars wanted input at =
    case wanted of
        [] ->
            Just at

        first :: rest ->
            if Array.get at input.text == Just first then
                exactlyChars rest input (at + 1)

            else
                Nothing


{-| The text, after any spaces.
-}
symbol : String -> Rule String
symbol text input at =
    Maybe.map (Tuple.pair text) (exactly text input (pastSpaces input at))


{-| A word of the grammar's own, which is not the start of a longer word.
-}
keyword : String -> Rule String
keyword name input at =
    case symbol name input at of
        Just ( _, end ) ->
            if isAlphaNum (charAt input end) then
                Nothing

            else
                Just ( name, end )

        Nothing ->
            Nothing


{-| After any spaces, the characters up to where `endOf` says the word that starts there ends.
-}
word : (Input -> Int -> Int) -> Rule String
word endOf input at =
    let
        start =
            pastSpaces input at

        end =
            endOf input start
    in
    if end == start then
        Nothing

    else
        Just ( slice input start end, end )


ident : Rule String
ident =
    word identEnd


identEnd : Input -> Int -> Int
identEnd input start =
    if isLetter (charAt input start) then
        let
            afterLetters =
                past isAlphaNum input (start + 1)
        in
        if charAt input afterLetters == '\'' then
            afterLetters + 1

        else
            afterLetters

    else
        start


number : Rule Float
number input at =
    case word numberEnd input at of
        Just ( digits, end ) ->
            Maybe.map (\value -> ( value, end )) (String.toFloat digits)

        Nothing ->
            Nothing


numberEnd : Input -> Int -> Int
numberEnd input start =
    let
        afterWhole =
            past Char.isDigit input start
    in
    if afterWhole == start then
        start

    else if charAt input afterWhole == '.' && Char.isDigit (charAt input (afterWhole + 1)) then
        past Char.isDigit input (afterWhole + 1)

    else
        afterWhole


opSeq : Rule String
opSeq =
    word (past isOpChar)


{-| A letter of any alphabet.
-}
isLetter : Char -> Bool
isLetter char =
    Char.isAlpha char || (Char.toCode char > 127 && Char.toUpper char /= Char.toLower char)


isAlphaNum : Char -> Bool
isAlphaNum char =
    isLetter char || Char.isDigit char


isOpChar : Char -> Bool
isOpChar char =
    not (isAlphaNum char || Preprocess.isMark char || List.member char keptFromOperators)


keptFromOperators : List Char
keptFromOperators =
    [ ' ', '\t', '\n', '\u{000D}', '(', ')', '{', '}', '[', ']', ',', ':', '@', '_', '"', '\\' ]


{-| The first of the candidates that is exactly what is here, and where it ends.
-}
firstOf : List String -> Input -> Int -> Maybe ( String, Int )
firstOf candidates input at =
    case candidates of
        [] ->
            Nothing

        candidate :: others ->
            case exactly candidate input at of
                Just end ->
                    Just ( candidate, end )

                Nothing ->
                    firstOf others input at


{-| The first of the candidates that is here, if no more of an operator runs on from it.
-}
standingAlone : List String -> Rule String
standingAlone candidates input at =
    case firstOf candidates input (pastSpaces input at) of
        Just ( candidate, end ) ->
            if isOpChar (charAt input end) then
                Nothing

            else
                Just ( candidate, end )

        Nothing ->
            Nothing


reserved : List String
reserved =
    List.concat
        [ [ ">>", "<<", "<:", "::", "→", "⇒", "∀", "∷" ]
        , [ "×", "/", "+", "-", "≤", "≥", "<", ">" ]
        , [ "=", "≠", "∧", "∨", "√", "¬", "." ]
        , [ "⌊", "⌋", "⌈", "⌉" ]
        ]


{-| A run of operator glyphs that is not the grammar's own or a declared prefix or outfix operator.
-}
userInfixOp : Rule String
userInfixOp input at =
    case standingAlone (reserved ++ signsOf input.operators) input at of
        Just _ ->
            Nothing

        Nothing ->
            opSeq input at


signsOf : Operators -> List String
signsOf operators =
    operators.prefix ++ List.concatMap (\outfix -> [ outfix.open, outfix.close ]) operators.outfix


mark : Char -> Rule ()
mark wanted input at =
    let
        start =
            pastSpaces input at
    in
    if charAt input start == wanted then
        Just ( (), start + 1 )

    else
        Nothing


eol : Rule ()
eol =
    mark Preprocess.eol


indent : Rule ()
indent =
    mark Preprocess.indent


dedent : Rule ()
dedent =
    mark Preprocess.dedent


aType : Rule Type
aType input at =
    oneOf
        [ map RecordType (inParentheses fieldGroup)
        , map TupleType (inParentheses aType)
        , map NamedType ident
        ]
        input
        at


fieldGroup : Rule A.Param
fieldGroup =
    succeed A.Param |> keep (separatedBy "," ident) |> skip (symbol ":") |> keep aType


procType : Rule A.ProcessType
procType =
    oneOf
        [ succeed A.StreamType |> keep aType |> skip (symbol ">>") |> keep aType
        , map A.NamedProcess ident
        ]


type alias Signature =
    { params : Maybe (List A.Param)
    , type_ : A.ProcessType
    }


{-| (params) : process type
-}
paramProcType : Rule Signature
paramProcType =
    succeed Signature |> keep (map Just (inParentheses fieldGroup)) |> skip (symbol ":") |> keep procType


typeDef : Rule A.TopLevel
typeDef =
    oneOf
        [ succeed A.TypeDef |> keep ident |> skip (symbol "<:") |> keep aType |> skip eol
        , succeed (\name signature -> A.ProcessTypeDef name signature.params signature.type_)
            |> keep ident
            |> skip (symbol "::")
            |> keep (oneOf [ paramProcType, map (Signature Nothing) procType ])
            |> skip eol
        ]


operand : Rule A.Operand
operand =
    succeed A.Operand |> skip (symbol "(") |> keep ident |> skip (symbol ":") |> keep aType |> skip (symbol ")")


{-| An operator definition's first line: what it is but for its body.
-}
opDefHeader : Rule (Expr -> A.OpDef)
opDefHeader =
    oneOf
        [ succeed infixOperator
            |> keep operand
            |> keep opSeq
            |> keep operand
            |> skip (symbol ":")
            |> keep aType
        , succeed outfixOperator
            |> keep opSeq
            |> keep operand
            |> keep opSeq
            |> skip (symbol ":")
            |> keep aType
        , succeed prefixOperator
            |> keep opSeq
            |> keep operand
            |> skip (symbol ":")
            |> keep aType
        ]


infixOperator : A.Operand -> String -> A.Operand -> Type -> Expr -> A.OpDef
infixOperator left op right resultType body =
    { fixity = A.Infix, op = op, closeOp = Nothing, params = [ left, right ], resultType = resultType, body = body }


outfixOperator : String -> A.Operand -> String -> Type -> Expr -> A.OpDef
outfixOperator open inside close resultType body =
    { fixity = A.Outfix, op = open, closeOp = Just close, params = [ inside ], resultType = resultType, body = body }


prefixOperator : String -> A.Operand -> Type -> Expr -> A.OpDef
prefixOperator op after resultType body =
    { fixity = A.Prefix, op = op, closeOp = Nothing, params = [ after ], resultType = resultType, body = body }


opDef : Rule A.TopLevel
opDef =
    succeed (\header body -> A.Operator (header body))
        |> keep opDefHeader
        |> skip eol
        |> skip indent
        |> keep expr
        |> skip eol
        |> skip dedent


process : Rule A.TopLevel
process =
    succeed
        (\header body ->
            A.ProcessDef
                { name = header.name
                , params = header.signature.params
                , type_ = header.signature.type_
                , prologue = body.prologue
                , forAlls = body.forAlls
                , flush = body.flush
                }
        )
        |> keep processLine
        |> keep processBody


type alias ProcessHeader =
    { name : String
    , signature : Signature
    }


processLine : Rule ProcessHeader
processLine =
    succeed ProcessHeader
        |> keep ident
        |> keep (oneOf [ paramProcType, succeed (Signature Nothing) |> skip (symbol ":") |> keep procType ])
        |> skip eol


type alias ProcessBody =
    { prologue : List Statement
    , forAlls : List A.ForAll
    , flush : List Statement
    }


processBody : Rule ProcessBody
processBody =
    succeed ProcessBody |> skip indent |> keep (many statement) |> keep (many forAll) |> keep (many statement) |> skip dedent


forAll : Rule A.ForAll
forAll =
    succeed (\line body -> { line | body = body })
        |> keep forAllLine
        |> keep (oneOf [ block, succeed [] ])


{-| A ∀'s own line: what it takes from the stream, with no body yet.
-}
forAllLine : Rule A.ForAll
forAllLine =
    succeed (\taken cons scan -> { pattern = taken, cons = cons, scan = scan, body = [] })
        |> skip (symbol "∀")
        |> keep pattern
        |> keep (oneOf [ consPart, succeed A.NoCons ])
        |> keep (optional withClause)
        |> skip eol


{-| `∷ pattern`, perhaps `by @key`; or `∷ ∅`.
-}
consPart : Rule A.Cons
consPart =
    oneOf
        [ succeed A.ConsPattern
            |> skip (symbol "∷")
            |> keep pattern
            |> keep (optional (succeed identity |> skip (keyword "by") |> keep keyRef))
        , succeed A.ConsEnd |> skip (symbol "∷") |> skip (symbol "∅")
        ]


{-| `with H = +[ h ] by @y`, or by several fields, `by (@y, @x)`
-}
withClause : Rule A.Scan
withClause =
    succeed A.Scan
        |> skip (keyword "with")
        |> keep ident
        |> skip (symbol "=")
        |> keep opSeq
        |> skip (symbol "[")
        |> keep expr
        |> skip (symbol "]")
        |> skip (keyword "by")
        |> keep (oneOf [ inParentheses keyRef, map List.singleton keyRef ])


block : Rule (List Statement)
block =
    succeed identity |> skip indent |> keep (many statement) |> skip dedent


statement : Rule Statement
statement =
    oneOf (ifStatement :: oneLineStatements)


oneLineStatements : List (Rule Statement)
oneLineStatements =
    [ outStatement, inStatement, forwarding, typedDecl, decl, patAssign ]


outStatement : Rule Statement
outStatement =
    map Out (sent ">>")


inStatement : Rule Statement
inStatement =
    map In (sent "<<")


{-| A line of one or more expressions, each with the sign before it: `>> a >> b`.
-}
sent : String -> Rule (List Expr)
sent sign =
    some (succeed identity |> skip (symbol sign) |> keep expr) |> skip eol


forwarding : Rule Statement
forwarding =
    succeed Forward |> skip (symbol "⇒") |> keep (separatedBy "→" stage) |> skip eol


typedDecl : Rule Statement
typedDecl =
    succeed (\name declared value -> Decl name (Just declared) value)
        |> keep ident
        |> skip (symbol ":")
        |> keep aType
        |> skip (symbol "=")
        |> keep expr
        |> skip eol


decl : Rule Statement
decl =
    succeed declOrAssign |> keep ident |> skip (symbol "=") |> keep expr |> skip eol


{-| `x = e` declares x. `x' = e` gives the x there already its next value.
-}
declOrAssign : String -> Expr -> Statement
declOrAssign name value =
    if String.endsWith "'" name then
        Assign (String.dropRight 1 name) value

    else
        Decl name Nothing value


patAssign : Rule Statement
patAssign =
    succeed PatAssign |> keep pattern |> skip (symbol "=") |> keep expr |> skip eol


ifStatement : Rule Statement
ifStatement input at =
    (succeed If
        |> skip (keyword "if")
        |> keep expr
        |> skip eol
        |> keep block
        |> keep (optional elsePart)
    )
        input
        at


elsePart : Rule (List Statement)
elsePart =
    oneOf
        [ succeed List.singleton |> skip (keyword "else") |> keep ifStatement
        , succeed identity |> skip (keyword "else") |> skip eol |> keep block
        ]


pattern : Rule Pattern
pattern input at =
    oneOf
        [ map TuplePat (inParentheses pattern)
        , succeed WildcardPat |> skip (symbol "_")
        , map VarPat ident
        ]
        input
        at


stage : Rule PipelineElem
stage =
    oneOf [ groupBy, reduceBy, stageApp, identityStage, map StageRef ident ]


groupBy : Rule PipelineElem
groupBy =
    succeed (\stable keys -> GroupBy keys (stable /= Nothing))
        |> skip (keyword "GroupBy")
        |> keep (optional (keyword "stable"))
        |> keep (inParentheses keyRef)


reduceBy : Rule PipelineElem
reduceBy =
    succeed ReduceBy
        |> skip (keyword "ReduceBy")
        |> skip (symbol "(")
        |> keep (separatedBy "," keyRef)
        |> skip (symbol ";")
        |> keep (separatedBy "," reduction)
        |> skip (symbol ")")


reduction : Rule A.Reduction
reduction =
    succeed A.Reduction |> keep ident |> skip (symbol "⊕") |> keep opSeq


keyRef : Rule String
keyRef =
    succeed identity |> skip (symbol "@") |> keep ident


stageApp : Rule PipelineElem
stageApp =
    succeed StageApp |> keep ident |> keep (inParentheses stageArg)


identityStage : Rule PipelineElem
identityStage =
    succeed IdentityPipeline |> skip (symbol "(") |> skip (symbol "→") |> skip (symbol ")")


stageArg : Rule A.StageArg
stageArg input at =
    oneOf
        [ map A.ArgPipeline multiPipeline
        , map A.ArgStage stageApp
        , map A.ArgStage identityStage
        , map A.ArgExpr expr
        ]
        input
        at


{-| Two stages or more, with → between.
-}
multiPipeline : Rule (List PipelineElem)
multiPipeline =
    succeed (::) |> keep stage |> keep (some (succeed identity |> skip (symbol "→") |> keep stage))


expr : Rule Expr
expr =
    chained (symbol "∨") andExpr


andExpr : Rule Expr
andExpr =
    chained (symbol "∧") eqExpr


eqExpr : Rule Expr
eqExpr =
    once (standingAlone [ "=", "≠" ]) relExpr


relExpr : Rule Expr
relExpr =
    once (standingAlone [ "≤", "≥", "<", ">" ]) addExpr


addExpr : Rule Expr
addExpr =
    chained (oneOf [ standingAlone [ "+", "-" ], userInfixOp ]) mulExpr


mulExpr : Rule Expr
mulExpr =
    chained (standingAlone [ "×", "/" ]) postExpr


{-| Operands with an operator between each two, taken from the left: `a - b - c` is `(a - b) - c`.
-}
chained : Rule String -> Rule Expr -> Rule Expr
chained operator side =
    side |> andThen (more operator side)


{-| What is on the left, and each operator and right side that follow it.
-}
more : Rule String -> Rule Expr -> Expr -> Rule Expr
more operator side left input at =
    case operation operator side left input at of
        Just ( joined, after ) ->
            more operator side joined input after

        Nothing ->
            Just ( left, at )


{-| One side alone, or two with an operator between: what does not chain, as a comparison.
-}
once : Rule String -> Rule Expr -> Rule Expr
once operator side =
    side |> andThen (\left -> oneOf [ operation operator side left, succeed left ])


{-| An operator and what is on its right, joined to what is on its left.
-}
operation : Rule String -> Rule Expr -> Expr -> Rule Expr
operation operator side left =
    succeed (\op right -> BinOp op left right) |> keep operator |> keep side


{-| e.field, any number of times, after `e : Type` or e.
-}
postExpr : Rule Expr
postExpr =
    unExpr |> andThen typed |> andThen fields


typed : Expr -> Rule Expr
typed value =
    oneOf
        [ succeed (Typed value) |> skip (symbol ":") |> keep aType
        , succeed value
        ]


fields : Expr -> Rule Expr
fields object input at =
    case (succeed (Field object) |> skip (symbol ".") |> keep ident) input at of
        Just ( field, after ) ->
            fields field input after

        Nothing ->
            Just ( object, at )


unExpr : Rule Expr
unExpr input at =
    oneOf
        [ succeed (UnOp "√_") |> skip (symbol "√") |> keep unExpr
        , succeed (UnOp "-_") |> skip (standingAlone [ "-" ]) |> keep unExpr
        , succeed (UnOp "¬_") |> skip (symbol "¬") |> keep unExpr
        , oneOf (List.map userPrefix input.operators.prefix)
        , primExpr
        ]
        input
        at


userPrefix : String -> Rule Expr
userPrefix op =
    succeed (UnOp (op ++ "_")) |> skip (symbol op) |> keep unExpr


primExpr : Rule Expr
primExpr input at =
    oneOf
        [ succeed identity |> skip (symbol "{") |> keep condExpr |> skip (symbol "}")
        , succeed (UnOp "⌊_⌋") |> skip (symbol "⌊") |> keep expr |> skip (symbol "⌋")
        , succeed (UnOp "⌈_⌉") |> skip (symbol "⌈") |> keep expr |> skip (symbol "⌉")
        , oneOf (List.map userOutfix input.operators.outfix)
        , map tupleUnlessOne (inParentheses expr)
        , succeed Tuple |> skip (symbol "[") |> keep (separatedBy "," expr) |> skip (symbol "]")
        , map Offset keyRef
        , map Num number
        , map Var ident
        ]
        input
        at


userOutfix : Outfix -> Rule Expr
userOutfix { open, close } =
    succeed (UnOp (open ++ "_" ++ close)) |> skip (symbol open) |> keep expr |> skip (symbol close)


tupleUnlessOne : List Expr -> Expr
tupleUnlessOne elements =
    case elements of
        [ only ] ->
            only

        _ ->
            Tuple elements


{-| value if condition, …, otherwise
-}
condExpr : Rule Expr
condExpr =
    expr |> andThen conditional


{-| After a value: `if condition,` and the rest of the conditional, or nothing more.
-}
conditional : Expr -> Rule Expr
conditional value =
    oneOf
        [ succeed (withCase value) |> skip (keyword "if") |> keep expr |> skip (symbol ",") |> keep condExpr
        , succeed value
        ]


withCase : Expr -> Expr -> Expr -> Expr
withCase value condition rest =
    case rest of
        Cond cases otherwise ->
            Cond ({ value = value, condition = condition } :: cases) otherwise

        _ ->
            Cond [ { value = value, condition = condition } ] rest


{-| Files in order, sharing one table of operators.
-}
parseProgram : List String -> Result String (List A.Module)
parseProgram sources =
    parseModules noOperators sources


parseModules : Operators -> List String -> Result String (List A.Module)
parseModules earlier sources =
    case sources of
        [] ->
            Ok []

        source :: later ->
            let
                operators =
                    declaredOps earlier source
            in
            parseModule operators source
                |> Result.andThen (\first -> Result.map ((::) first) (parseModules operators later))


parseModule : Operators -> String -> Result String A.Module
parseModule operators source =
    Preprocess.preprocess source
        |> Result.andThen (\prepared -> topLevels (inputFrom operators prepared) 0 [])


topLevels : Input -> Int -> List A.TopLevel -> Result String (List A.TopLevel)
topLevels input at done =
    if atEnd input at then
        Ok (List.reverse done)

    else
        case topLevel input at of
            Just ( declaration, after ) ->
                topLevels input after (declaration :: done)

            Nothing ->
                Err (complaint input at)


topLevel : Rule A.TopLevel
topLevel =
    oneOf [ typeDef, opDef, process ]


atEnd : Input -> Int -> Bool
atEnd input at =
    pastSpaces input at >= Array.length input.text


{-| The table with a source's prefix and outfix operators added.
-}
declaredOps : Operators -> String -> Operators
declaredOps earlier source =
    String.split "\n" source
        |> List.filter startsAtMargin
        |> List.filterMap wholeHeader
        |> List.foldl declare earlier


startsAtMargin : String -> Bool
startsAtMargin line =
    not (String.startsWith " " line || String.startsWith "\t" line)


{-| The operator definition a line is the header of, if it is one and nothing more.
-}
wholeHeader : String -> Maybe A.OpDef
wholeHeader line =
    let
        input =
            inputFrom noOperators { text = String.trimRight line, lineStarts = [] }
    in
    case opDefHeader input 0 of
        Just ( header, end ) ->
            if atEnd input end then
                Just (header (Num 0))

            else
                Nothing

        Nothing ->
            Nothing


declare : A.OpDef -> Operators -> Operators
declare definition operators =
    case ( definition.fixity, definition.closeOp ) of
        ( A.Prefix, _ ) ->
            if List.member definition.op operators.prefix then
                operators

            else
                { operators | prefix = operators.prefix ++ [ definition.op ] }

        ( A.Outfix, Just close ) ->
            { operators | outfix = withOutfix { open = definition.op, close = close } operators.outfix }

        _ ->
            operators


withOutfix : Outfix -> List Outfix -> List Outfix
withOutfix declared outfixes =
    case outfixes of
        [] ->
            [ declared ]

        first :: others ->
            if first.open == declared.open then
                declared :: others

            else
                first :: withOutfix declared others


{-| Why the definition that starts here could not be read.
-}
complaint : Input -> Int -> String
complaint input start =
    let
        numbered at =
            "line " ++ String.fromInt (lineAt input at) ++ ": "

        shown at =
            String.left 60 (slice input at (past (\char -> char /= Preprocess.eol) input at))
    in
    case firstUnreadable input (afterMarks input start) (definitionEnd input start) of
        Just at ->
            numbered at ++ "this is not Nile: " ++ shown at

        Nothing ->
            numbered start ++ "the lines of this definition can each be read, but not together: " ++ shown start


{-| The line of the source a place in the text is on.
-}
lineAt : Input -> Int -> Int
lineAt input at =
    let
        linesBefore =
            Array.slice 0 at input.text
                |> Array.filter (\char -> char == Preprocess.eol)
                |> Array.length
    in
    Maybe.withDefault 0 (List.head (List.drop linesBefore input.lineStarts))


definitionEnd : Input -> Int -> Int
definitionEnd input start =
    nextAtMargin input start 0


{-| The start of the next line at the margin, from a place where so many blocks are open.
-}
nextAtMargin : Input -> Int -> Int -> Int
nextAtMargin input at open =
    case Array.get at input.text of
        Nothing ->
            at

        Just char ->
            if char == Preprocess.indent then
                nextAtMargin input (at + 1) (open + 1)

            else if char == Preprocess.dedent then
                nextAtMargin input (at + 1) (open - 1)

            else if char == Preprocess.eol && open == 0 && charAt input (at + 1) /= Preprocess.indent then
                at + 1

            else
                nextAtMargin input (at + 1) open


afterMarks : Input -> Int -> Int
afterMarks input at =
    past (\char -> char == Preprocess.indent || char == Preprocess.dedent) input at


{-| The first line from here to there that is no kind of line.
-}
firstUnreadable : Input -> Int -> Int -> Maybe Int
firstUnreadable input at end =
    if at >= end then
        Nothing

    else
        case oneOf aLine input at of
            Just ( _, next ) ->
                firstUnreadable input (afterMarks input next) end

            Nothing ->
                Just at


{-| Every kind of line, each read to its end and no further.
-}
aLine : List (Rule ())
aLine =
    [ ignored typeDef
    , ignored (opDefHeader |> skip eol)
    , ignored processLine
    , ignored forAllLine
    , ignored (keyword "if" |> skip expr |> skip eol)
    , ignored (keyword "else" |> skip (keyword "if") |> skip expr |> skip eol)
    , ignored (keyword "else" |> skip eol)
    ]
        ++ List.map ignored oneLineStatements
        ++ [ ignored (expr |> skip eol) ]

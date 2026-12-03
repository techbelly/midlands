module Nile.Parse exposing (parseProgram)

{-| Nile source to its syntax tree. The grammar is the one in
umgeni/nile.ohm, read as that reads it: a rule's alternatives
are tried in order and the first to fit is taken; spaces may come before
anything a rule of the syntax names, and never inside a word.

A program's prefix and outfix operators have to be known before its
expressions can be read (`|x|` and `-x` are otherwise anybody's), so the
operator definitions' headers are found first, a line at a time.

-}

import Array exposing (Array)
import Nile.Ast as A exposing (Expr(..), Pattern(..), PipelineElem(..), Stmt(..), Type(..))
import Nile.Preprocess as Pre


{-| The operators a program has declared so far, in the order declared.
-}
type alias OpTable =
    { prefix : List String
    , outfix : List Outfix
    }


{-| An operator written around its operand, as `|x|` is.
-}
type alias Outfix =
    { open : String
    , close : String
    }


emptyOps : OpTable
emptyOps =
    { prefix = [], outfix = [] }


{-| What a rule reads from: the text, the operators that may be used in it,
and for each logical line of the text the line of the source it starts on.
-}
type alias Ctx =
    { src : Array Char
    , ops : OpTable
    , lineStarts : List Int
    }


{-| A rule: from a place in the text, what it read and where it stopped.
-}
type alias P a =
    Ctx -> Int -> Maybe ( a, Int )



-- COMBINING RULES


succeed : a -> P a
succeed a _ i =
    Just ( a, i )


keep : P a -> P (a -> b) -> P b
keep pa pf ctx i =
    case pf ctx i of
        Just ( f, j ) ->
            case pa ctx j of
                Just ( a, k ) ->
                    Just ( f a, k )

                Nothing ->
                    Nothing

        Nothing ->
            Nothing


skip : P x -> P a -> P a
skip px pa ctx i =
    case pa ctx i of
        Just ( a, j ) ->
            case px ctx j of
                Just ( _, k ) ->
                    Just ( a, k )

                Nothing ->
                    Nothing

        Nothing ->
            Nothing


map : (a -> b) -> P a -> P b
map f pa ctx i =
    Maybe.map (\( a, j ) -> ( f a, j )) (pa ctx i)


oneOf : List (P a) -> P a
oneOf rules ctx i =
    case rules of
        [] ->
            Nothing

        rule :: rest ->
            case rule ctx i of
                Nothing ->
                    oneOf rest ctx i

                found ->
                    found


many : P a -> P (List a)
many rule ctx i =
    manyHelp rule ctx i []


manyHelp : P a -> Ctx -> Int -> List a -> Maybe ( List a, Int )
manyHelp rule ctx i done =
    case rule ctx i of
        Just ( a, j ) ->
            if j == i then
                Just ( List.reverse (a :: done), j )

            else
                manyHelp rule ctx j (a :: done)

        Nothing ->
            Just ( List.reverse done, i )


some : P a -> P (List a)
some rule ctx i =
    case many rule ctx i of
        Just ( [], _ ) ->
            Nothing

        other ->
            other


optional : P a -> P (Maybe a)
optional rule ctx i =
    case rule ctx i of
        Just ( a, j ) ->
            Just ( Just a, j )

        Nothing ->
            Just ( Nothing, i )


{-| One or more, with a separator between.
-}
sepBy1 : String -> P a -> P (List a)
sepBy1 sep rule =
    succeed (::)
        |> keep rule
        |> keep (many (succeed identity |> skip (lit sep) |> keep rule))



-- WORDS: no spaces inside these


charAt : Ctx -> Int -> Char
charAt ctx i =
    Maybe.withDefault '\u{0000}' (Array.get i ctx.src)


spaces : Ctx -> Int -> Int
spaces ctx i =
    let
        c =
            charAt ctx i
    in
    if c == ' ' || c == '\t' then
        spaces ctx (i + 1)

    else
        i


{-| The text exactly, where we are.
-}
exactly : String -> Ctx -> Int -> Maybe Int
exactly text ctx i =
    exactlyChars (String.toList text) ctx i


exactlyChars : List Char -> Ctx -> Int -> Maybe Int
exactlyChars chars ctx i =
    case chars of
        [] ->
            Just i

        c :: rest ->
            if Array.get i ctx.src == Just c then
                exactlyChars rest ctx (i + 1)

            else
                Nothing


{-| The text, after any spaces.
-}
lit : String -> P ()
lit text ctx i =
    Maybe.map (\j -> ( (), j )) (exactly text ctx (spaces ctx i))


{-| A letter of any alphabet. `Char.isAlpha` knows only A to Z; beyond
those, a letter is taken to be what has an upper and a lower case.
-}
isLetter : Char -> Bool
isLetter c =
    Char.isAlpha c || (Char.toCode c > 127 && Char.toUpper c /= Char.toLower c)


isAlnum : Char -> Bool
isAlnum c =
    isLetter c || Char.isDigit c


{-| What an operator can be made of: anything but space, brackets, the
punctuation the grammar keeps for itself, letters and digits.
-}
isOpChar : Char -> Bool
isOpChar c =
    not
        (Char.toCode c
            <= 3
            || List.member c [ ' ', '\t', '\n', '\u{000D}', '(', ')', '{', '}', '[', ']', ',', ':', '@', '_', '"', '\\' ]
            || isLetter c
            || Char.isDigit c
        )


while : (Char -> Bool) -> Ctx -> Int -> Int
while ok ctx i =
    case Array.get i ctx.src of
        Just c ->
            if ok c then
                while ok ctx (i + 1)

            else
                i

        Nothing ->
            i


slice : Ctx -> Int -> Int -> String
slice ctx from to =
    String.fromList (Array.toList (Array.slice from to ctx.src))


ident : P String
ident ctx i0 =
    let
        i =
            spaces ctx i0
    in
    if isLetter (charAt ctx i) && Array.get i ctx.src /= Nothing then
        let
            j =
                while isAlnum ctx (i + 1)

            k =
                if Array.get j ctx.src == Just '\'' then
                    j + 1

                else
                    j
        in
        Just ( slice ctx i k, k )

    else
        Nothing


{-| A word that is not the start of a longer one.
-}
keyword : String -> P ()
keyword word ctx i =
    case exactly word ctx (spaces ctx i) of
        Just j ->
            if isAlnum (charAt ctx j) && Array.get j ctx.src /= Nothing then
                Nothing

            else
                Just ( (), j )

        Nothing ->
            Nothing


number : P Float
number ctx i0 =
    let
        i =
            spaces ctx i0

        j =
            while Char.isDigit ctx i
    in
    if j == i then
        Nothing

    else
        let
            k =
                if Array.get j ctx.src == Just '.' && Char.isDigit (charAt ctx (j + 1)) then
                    while Char.isDigit ctx (j + 1)

                else
                    j
        in
        Maybe.map (\n -> ( n, k )) (String.toFloat (slice ctx i k))


opSeq : P String
opSeq ctx i0 =
    let
        i =
            spaces ctx i0

        j =
            while isOpChar ctx i
    in
    if j == i then
        Nothing

    else
        Just ( slice ctx i j, j )


{-| One of these and then no more operator: the builtin operators.
-}
builtinOp : List String -> P String
builtinOp ops ctx i0 =
    let
        i =
            spaces ctx i0

        try candidates =
            case candidates of
                [] ->
                    Nothing

                op :: rest ->
                    case exactly op ctx i of
                        Just j ->
                            if isOpChar (charAt ctx j) && Array.get j ctx.src /= Nothing then
                                Nothing

                            else
                                Just ( op, j )

                        Nothing ->
                            try rest
    in
    try ops


reserved : List String
reserved =
    [ ">>", "<<", "<:", "::", "→", "⇒", "∀", "∷", "×", "/", "+", "-", "≤", "≥", "<", ">", "=", "≠", "∧", "∨", "√", "¬", ".", "⌊", "⌋", "⌈", "⌉" ]


{-| A run of operator glyphs that is not one of the grammar's own (or a
declared prefix or outfix operator) standing alone.
-}
userInfixOp : P String
userInfixOp ctx i0 =
    let
        i =
            spaces ctx i0

        extra =
            ctx.ops.prefix ++ List.concatMap (\outfix -> [ outfix.open, outfix.close ]) ctx.ops.outfix

        firstReserved candidates =
            case candidates of
                [] ->
                    Nothing

                tok :: rest ->
                    case exactly tok ctx i of
                        Just j ->
                            Just j

                        Nothing ->
                            firstReserved rest

        standsAlone =
            case firstReserved (reserved ++ extra) of
                Just j ->
                    not (isOpChar (charAt ctx j) && Array.get j ctx.src /= Nothing)

                Nothing ->
                    False
    in
    if standsAlone then
        Nothing

    else
        opSeq ctx i


mark : Char -> P ()
mark c ctx i0 =
    let
        i =
            spaces ctx i0
    in
    if Array.get i ctx.src == Just c then
        Just ( (), i + 1 )

    else
        Nothing


eol : P ()
eol =
    mark Pre.eol


indent : P ()
indent =
    mark Pre.indent


dedent : P ()
dedent =
    mark Pre.dedent



-- TYPES


aType : P Type
aType ctx i =
    oneOf
        [ succeed RecordType |> skip (lit "(") |> keep (sepBy1 "," fieldGroup) |> skip (lit ")")
        , succeed TupleType |> skip (lit "(") |> keep (sepBy1 "," aType) |> skip (lit ")")
        , map NamedType ident
        ]
        ctx
        i


fieldGroup : P A.Param
fieldGroup ctx i =
    (succeed A.Param |> keep (sepBy1 "," ident) |> skip (lit ":") |> keep aType) ctx i


procType : P A.ProcessType
procType =
    oneOf
        [ succeed A.StreamType |> keep aType |> skip (lit ">>") |> keep aType
        , map A.NamedProcess ident
        ]


{-| (params) : process type
-}
paramProcType : P ( List A.Param, A.ProcessType )
paramProcType =
    succeed Tuple.pair |> skip (lit "(") |> keep (sepBy1 "," fieldGroup) |> skip (lit ")") |> skip (lit ":") |> keep procType


typeDef : P A.TopLevel
typeDef =
    oneOf
        [ succeed A.TypeDef |> keep ident |> skip (lit "<:") |> keep aType |> skip eol
        , succeed (\name ( params, t ) -> A.ProcessTypeDef name params t)
            |> keep ident
            |> skip (lit "::")
            |> keep (oneOf [ map (\( params, t ) -> ( Just params, t )) paramProcType, map (\t -> ( Nothing, t )) procType ])
            |> skip eol
        ]



-- OPERATOR DEFINITIONS


typedName : P ( String, Type )
typedName =
    succeed Tuple.pair |> skip (lit "(") |> keep ident |> skip (lit ":") |> keep aType |> skip (lit ")")


{-| An operator definition's first line: what it is but for its body.
-}
opDefHeader : P (Expr -> A.OpDef)
opDefHeader =
    oneOf
        [ succeed (\a op b result -> A.OpDef A.Infix op Nothing [ a, b ] result)
            |> keep typedName
            |> keep opSeq
            |> keep typedName
            |> skip (lit ":")
            |> keep aType
        , succeed (\open a close result -> A.OpDef A.Outfix open (Just close) [ a ] result)
            |> keep opSeq
            |> keep typedName
            |> keep opSeq
            |> skip (lit ":")
            |> keep aType
        , succeed (\op a result -> A.OpDef A.Prefix op Nothing [ a ] result)
            |> keep opSeq
            |> keep typedName
            |> skip (lit ":")
            |> keep aType
        ]


opDef : P A.TopLevel
opDef =
    succeed (\header body -> A.Operator (header body))
        |> keep opDefHeader
        |> skip eol
        |> skip indent
        |> keep expr
        |> skip eol
        |> skip dedent



-- PROCESSES


process : P A.TopLevel
process =
    succeed (\( name, ( params, t ) ) ( prologue, forAlls, flush ) -> A.ProcessDef { name = name, params = params, type_ = t, prologue = prologue, forAlls = forAlls, flush = flush })
        |> keep processLine
        |> keep (succeed (\a b c -> ( a, b, c )) |> skip indent |> keep (many stmt) |> keep (many forAll) |> keep (many stmt) |> skip dedent)


{-| A process's first line: its name, its parameters if it has any, and
its type.
-}
processLine : P ( String, ( Maybe (List A.Param), A.ProcessType ) )
processLine =
    succeed Tuple.pair
        |> keep ident
        |> keep
            (oneOf
                [ map (\( params, t ) -> ( Just params, t )) paramProcType
                , succeed (\t -> ( Nothing, t )) |> skip (lit ":") |> keep procType
                ]
            )
        |> skip eol


forAll : P A.ForAll
forAll =
    succeed (\arm body -> { arm | body = Maybe.withDefault [] body })
        |> keep forAllLine
        |> keep (optional block)


{-| A ∀'s own line: what it takes from the stream, with no body yet.
-}
forAllLine : P A.ForAll
forAllLine =
    succeed (\pat cons scan -> { pattern = pat, cons = Maybe.withDefault A.NoCons cons, scan = scan, body = [] })
        |> skip (lit "∀")
        |> keep pattern
        |> keep
            (optional
                (oneOf
                    [ succeed A.ConsPattern
                        |> skip (lit "∷")
                        |> keep pattern
                        |> keep (optional (succeed identity |> skip (keyword "by") |> skip (lit "@") |> keep ident))
                    , succeed A.ConsEnd |> skip (lit "∷") |> skip (lit "∅")
                    ]
                )
            )
        |> keep
            (optional
                (succeed A.Scan
                    |> skip (keyword "with")
                    |> keep ident
                    |> skip (lit "=")
                    |> keep opSeq
                    |> skip (lit "[")
                    |> keep expr
                    |> skip (lit "]")
                    |> skip (keyword "by")
                    |> skip (lit "@")
                    |> keep ident
                )
            )
        |> skip eol


block : P (List Stmt)
block ctx i =
    (succeed identity |> skip indent |> keep (many stmt) |> skip dedent) ctx i



-- STATEMENTS


stmt : P Stmt
stmt ctx i =
    oneOf (ifStmt :: oneLineStmts) ctx i


{-| The statements that are a line each (an `if` has a block under it).
-}
oneLineStmts : List (P Stmt)
oneLineStmts =
    [ succeed Out |> keep (some (succeed identity |> skip (lit ">>") |> keep expr)) |> skip eol
    , succeed In |> keep (some (succeed identity |> skip (lit "<<") |> keep expr)) |> skip eol
    , succeed Forward |> skip (lit "⇒") |> keep (sepBy1 "→" stage) |> skip eol
    , succeed (\name t value -> Decl name (Just t) value) |> keep ident |> skip (lit ":") |> keep aType |> skip (lit "=") |> keep expr |> skip eol
    , succeed
        (\name value ->
            if String.endsWith "'" name then
                Assign (String.dropRight 1 name) value

            else
                Decl name Nothing value
        )
        |> keep ident
        |> skip (lit "=")
        |> keep expr
        |> skip eol
    , succeed PatAssign |> keep pattern |> skip (lit "=") |> keep expr |> skip eol
    ]


ifStmt : P Stmt
ifStmt ctx i =
    (succeed If
        |> skip (keyword "if")
        |> keep expr
        |> skip eol
        |> keep block
        |> keep
            (optional
                (oneOf
                    [ succeed List.singleton |> skip (keyword "else") |> keep ifStmt
                    , succeed identity |> skip (keyword "else") |> skip eol |> keep block
                    ]
                )
            )
    )
        ctx
        i


pattern : P Pattern
pattern ctx i =
    oneOf
        [ succeed TuplePat |> skip (lit "(") |> keep (sepBy1 "," pattern) |> skip (lit ")")
        , succeed WildcardPat |> skip (lit "_")
        , map VarPat ident
        ]
        ctx
        i



-- PIPELINES


stage : P PipelineElem
stage ctx i =
    oneOf
        [ succeed (\stable keys -> GroupBy keys (stable /= Nothing))
            |> skip (keyword "GroupBy")
            |> keep (optional (keyword "stable"))
            |> skip (lit "(")
            |> keep (sepBy1 "," keyRef)
            |> skip (lit ")")
        , succeed ReduceBy
            |> skip (keyword "ReduceBy")
            |> skip (lit "(")
            |> keep (sepBy1 "," keyRef)
            |> skip (lit ";")
            |> keep (sepBy1 "," (succeed Tuple.pair |> keep ident |> skip (lit "⊕") |> keep opSeq))
            |> skip (lit ")")
        , stageApp
        , identityStage
        , map StageRef ident
        ]
        ctx
        i


keyRef : P String
keyRef =
    succeed identity |> skip (lit "@") |> keep ident


stageApp : P PipelineElem
stageApp ctx i =
    (succeed StageApp |> keep ident |> skip (lit "(") |> keep (sepBy1 "," stageArg) |> skip (lit ")")) ctx i


identityStage : P PipelineElem
identityStage =
    succeed IdentityPipeline |> skip (lit "(") |> skip (lit "→") |> skip (lit ")")


stageArg : P A.StageArg
stageArg ctx i =
    oneOf
        [ succeed (\first rest -> A.ArgPipeline (first :: rest)) |> keep stage |> keep (some (succeed identity |> skip (lit "→") |> keep stage))
        , map A.ArgStage stageApp
        , map A.ArgStage identityStage
        , map A.ArgExpr expr
        ]
        ctx
        i



-- EXPRESSIONS, loosest first


expr : P Expr
expr ctx i =
    leftAssoc (map (always "∨") (lit "∨")) andExpr ctx i


andExpr : P Expr
andExpr ctx i =
    leftAssoc (map (always "∧") (lit "∧")) eqExpr ctx i


{-| A comparison does not chain: one operator, or none.
-}
eqExpr : P Expr
eqExpr ctx i =
    once (builtinOp [ "=", "≠" ]) relExpr ctx i


relExpr : P Expr
relExpr ctx i =
    once (builtinOp [ "≤", "≥", "<", ">" ]) addExpr ctx i


addExpr : P Expr
addExpr ctx i =
    leftAssoc (oneOf [ builtinOp [ "+", "-" ], userInfixOp ]) mulExpr ctx i


mulExpr : P Expr
mulExpr ctx i =
    leftAssoc (builtinOp [ "×", "/" ]) postExpr ctx i


leftAssoc : P String -> P Expr -> P Expr
leftAssoc op operand ctx i =
    case operand ctx i of
        Just ( left, j ) ->
            leftMore op operand left ctx j

        Nothing ->
            Nothing


leftMore : P String -> P Expr -> Expr -> Ctx -> Int -> Maybe ( Expr, Int )
leftMore op operand left ctx i =
    case (succeed (\o right -> BinOp o left right) |> keep op |> keep operand) ctx i of
        Just ( e, j ) ->
            leftMore op operand e ctx j

        Nothing ->
            Just ( left, i )


once : P String -> P Expr -> P Expr
once op operand ctx i =
    case operand ctx i of
        Just ( left, j ) ->
            case (succeed (\o right -> BinOp o left right) |> keep op |> keep operand) ctx j of
                Nothing ->
                    Just ( left, j )

                found ->
                    found

        Nothing ->
            Nothing


{-| e.field, any number of times, after `e : Type` or e.
-}
postExpr : P Expr
postExpr ctx i =
    case unExpr ctx i of
        Just ( e, j ) ->
            let
                ( seed, k ) =
                    case (succeed (Typed e) |> skip (lit ":") |> keep aType) ctx j of
                        Just typed ->
                            typed

                        Nothing ->
                            ( e, j )
            in
            fieldsOf seed ctx k

        Nothing ->
            Nothing


fieldsOf : Expr -> Ctx -> Int -> Maybe ( Expr, Int )
fieldsOf e ctx i =
    case (succeed (Field e) |> skip (lit ".") |> keep ident) ctx i of
        Just ( field, j ) ->
            fieldsOf field ctx j

        Nothing ->
            Just ( e, i )


unExpr : P Expr
unExpr ctx i =
    oneOf
        [ succeed (UnOp "√_") |> skip (lit "√") |> keep unExpr
        , succeed (UnOp "-_") |> skip (builtinOp [ "-" ]) |> keep unExpr
        , succeed (UnOp "¬_") |> skip (lit "¬") |> keep unExpr
        , oneOf (List.map (\op -> succeed (UnOp (op ++ "_")) |> skip (lit op) |> keep unExpr) ctx.ops.prefix)
        , primExpr
        ]
        ctx
        i


primExpr : P Expr
primExpr ctx i =
    oneOf
        [ succeed identity |> skip (lit "{") |> keep condExpr |> skip (lit "}")
        , succeed (UnOp "⌊_⌋") |> skip (lit "⌊") |> keep expr |> skip (lit "⌋")
        , succeed (UnOp "⌈_⌉") |> skip (lit "⌈") |> keep expr |> skip (lit "⌉")
        , oneOf (List.map (\{ open, close } -> succeed (UnOp (open ++ "_" ++ close)) |> skip (lit open) |> keep expr |> skip (lit close)) ctx.ops.outfix)
        , succeed
            (\elements ->
                case elements of
                    [ only ] ->
                        only

                    _ ->
                        Tuple elements
            )
            |> skip (lit "(")
            |> keep (sepBy1 "," expr)
            |> skip (lit ")")
        , succeed Tuple |> skip (lit "[") |> keep (sepBy1 "," expr) |> skip (lit "]")
        , succeed Offset |> skip (lit "@") |> keep ident
        , map Num number
        , map Var ident
        ]
        ctx
        i


{-| value if condition, …, otherwise
-}
condExpr : P Expr
condExpr ctx i =
    case expr ctx i of
        Just ( value, j ) ->
            case (succeed Tuple.pair |> skip (keyword "if") |> keep expr |> skip (lit ",") |> keep condExpr) ctx j of
                Just ( ( cond, rest ), k ) ->
                    case rest of
                        Cond cases otherwise ->
                            Just ( Cond (( value, cond ) :: cases) otherwise, k )

                        _ ->
                            Just ( Cond [ ( value, cond ) ] rest, k )

                Nothing ->
                    Just ( value, j )

        Nothing ->
            Nothing



-- A PROGRAM


{-| Files in order, sharing one table of operators.
-}
parseProgram : List String -> Result String (List A.Module)
parseProgram sources =
    parseModules emptyOps sources


parseModules : OpTable -> List String -> Result String (List A.Module)
parseModules earlier sources =
    case sources of
        [] ->
            Ok []

        source :: later ->
            let
                ops =
                    declaredOps earlier source
            in
            parseModule ops source
                |> Result.andThen (\first -> Result.map ((::) first) (parseModules ops later))


{-| One source file, given the operators that it and the files before it
declare.
-}
parseModule : OpTable -> String -> Result String A.Module
parseModule ops source =
    Pre.preprocess source
        |> Result.andThen
            (\prepared ->
                topLevels { src = Array.fromList (String.toList prepared.text), ops = ops, lineStarts = prepared.lineStarts } 0 []
            )


topLevels : Ctx -> Int -> List A.TopLevel -> Result String (List A.TopLevel)
topLevels ctx i done =
    if atEnd ctx i then
        Ok (List.reverse done)

    else
        case oneOf [ typeDef, opDef, process ] ctx i of
            Just ( decl, j ) ->
                topLevels ctx j (decl :: done)

            Nothing ->
                Err (complaint ctx i)


{-| Whether nothing but spaces is left to read.
-}
atEnd : Ctx -> Int -> Bool
atEnd ctx i =
    spaces ctx i >= Array.length ctx.src



-- THE OPERATORS A SOURCE DECLARES


{-| The table with a source's prefix and outfix operators added. A line
declares one if it starts at the margin and is, whole, an operator
definition's header.
-}
declaredOps : OpTable -> String -> OpTable
declaredOps earlier source =
    String.split "\n" source
        |> List.filter startsAtMargin
        |> List.filterMap wholeHeader
        |> List.foldl declare earlier


startsAtMargin : String -> Bool
startsAtMargin line =
    not (String.startsWith " " line || String.startsWith "\t" line)


{-| The operator definition a line is the header of, if it is one and
nothing more. It is read before any operator is known, as a header needs
none.
-}
wholeHeader : String -> Maybe A.OpDef
wholeHeader line =
    let
        ctx =
            { src = Array.fromList (String.toList (String.trimRight line)), ops = emptyOps, lineStarts = [] }
    in
    case opDefHeader ctx 0 of
        Just ( header, end ) ->
            if atEnd ctx end then
                -- only the operator is wanted, so any body will do
                Just (header (Num 0))

            else
                Nothing

        Nothing ->
            Nothing


declare : A.OpDef -> OpTable -> OpTable
declare def ops =
    case ( def.fixity, def.closeOp ) of
        ( A.Prefix, _ ) ->
            if List.member def.op ops.prefix then
                ops

            else
                { ops | prefix = ops.prefix ++ [ def.op ] }

        ( A.Outfix, Just close ) ->
            { ops | outfix = withOutfix { open = def.op, close = close } ops.outfix }

        _ ->
            ops


{-| An outfix operator declared a second time keeps its place among the
others, and closes as the later declaration says.
-}
withOutfix : Outfix -> List Outfix -> List Outfix
withOutfix declared outfixes =
    if List.any (\outfix -> outfix.open == declared.open) outfixes then
        List.map
            (\outfix ->
                if outfix.open == declared.open then
                    declared

                else
                    outfix
            )
            outfixes

    else
        outfixes ++ [ declared ]



-- SAYING WHAT IS WRONG


{-| Why the definition that starts here could not be read. Most mistakes
are inside one line, so each of its lines is tried by itself, as any kind
of line Nile has; the first that cannot be read is the one named. If every
line reads, they do not go together (a statement where a ∀ should be, a
block under nothing), and the definition is named.
-}
complaint : Ctx -> Int -> String
complaint ctx start =
    let
        numbered at =
            "line " ++ String.fromInt (lineAt ctx at) ++ ": "

        text at =
            String.left 60 (slice ctx at (while (\c -> c /= Pre.eol) ctx at))
    in
    case firstUnreadable ctx (afterMarks ctx start) (definitionEnd ctx start) of
        Just at ->
            numbered at ++ "this is not Nile: " ++ text at

        Nothing ->
            numbered start ++ "the lines of this definition can each be read, but not together: " ++ text start


{-| The line of the source a place in the text is on. Every logical line
ends in one end of line mark, so the marks before a place count the logical
lines before it.
-}
lineAt : Ctx -> Int -> Int
lineAt ctx at =
    let
        linesBefore =
            List.length (List.filter (\c -> c == Pre.eol) (Array.toList (Array.slice 0 at ctx.src)))
    in
    Maybe.withDefault 0 (List.head (List.drop linesBefore ctx.lineStarts))


{-| Where the definition that starts here ends: at the next line that
starts at the margin, which is where no block is open.
-}
definitionEnd : Ctx -> Int -> Int
definitionEnd ctx start =
    let
        walk at depth =
            case Array.get at ctx.src of
                Nothing ->
                    at

                Just c ->
                    if c == Pre.indent then
                        walk (at + 1) (depth + 1)

                    else if c == Pre.dedent then
                        walk (at + 1) (depth - 1)

                    else if c == Pre.eol && depth == 0 && Array.get (at + 1) ctx.src /= Just Pre.indent then
                        at + 1

                    else
                        walk (at + 1) depth
    in
    walk start 0


afterMarks : Ctx -> Int -> Int
afterMarks ctx at =
    case Array.get at ctx.src of
        Just c ->
            if c == Pre.indent || c == Pre.dedent then
                afterMarks ctx (at + 1)

            else
                at

        Nothing ->
            at


{-| The first line from here to there that is no kind of line.
-}
firstUnreadable : Ctx -> Int -> Int -> Maybe Int
firstUnreadable ctx at end =
    if at >= end then
        Nothing

    else
        case oneOf aLine ctx at of
            Just ( _, next ) ->
                firstUnreadable ctx (afterMarks ctx next) end

            Nothing ->
                Just at


{-| Every kind of line, each read to its end and no further.
-}
aLine : List (P ())
aLine =
    let
        ignored rule =
            map (\_ -> ()) rule
    in
    [ ignored typeDef
    , ignored (opDefHeader |> skip eol)
    , ignored processLine
    , ignored forAllLine
    , ignored (succeed identity |> skip (keyword "if") |> keep expr |> skip eol)
    , ignored (succeed identity |> skip (keyword "else") |> skip (keyword "if") |> keep expr |> skip eol)
    , ignored (succeed () |> skip (keyword "else") |> skip eol)
    ]
        ++ List.map ignored oneLineStmts
        ++ [ ignored (expr |> skip eol) ]

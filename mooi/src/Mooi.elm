module Mooi exposing
    ( Error(..), M, Program, St, Value(..)
    , load, global, call, callNamed, apply, ask
    , succeed, refuse, broken, andThen, map, each, traverse, fold
    , same, truthy, isNull, toStr, describe, tagOf, plain
    , fn0, fn1, fn2, fn3, pure1, pure2, pure3
    )

{-| mooi: a small equational language for writing down what another
language means. A program is definitions; a definition is clauses tried in
order, each with patterns, perhaps a guard, and an expression. Functions are
curried by their arity, the host's and mooi's alike.

This is the evaluator. mooi's values are numbers, strings, truth values, one
missing value, lists, records and functions. A function may do something as
well as answer (a host's `emit` records a statement), so evaluation carries
the host's state along: everything that runs is an `M s a`, which takes the
state and gives an answer and the state after, or the reason there is none.

-}

import Dict exposing (Dict)
import Mooi.Lex
import Mooi.Parse
import Mooi.Syntax exposing (Binding, Clause, Expr(..), FieldInit(..), Lit(..), Pat(..))


type Value s
    = Null
    | Bool Bool
    | Num Float
    | Str String
    | List (List (Value s))
    | Rec (Dict String (Value s))
    | Fn (Function s)


{-| A function is curried by its arity: it keeps the arguments it is given,
latest first, until it has them all.
-}
type alias Function s =
    { arity : Int
    , given : List (Value s)
    , withAll : List (Value s) -> M s (Value s)
    }


{-| Why there is no answer: the host's `fail` refused the program (it is
beyond the host's reach, or wrong), or something is broken (a name unbound,
a non-function applied: a mistake in the equations or the host).
-}
type Error
    = Refused String
    | Broken String


{-| The host's state, and the definitions without parameters that have been
computed (each is computed once).
-}
type alias St s =
    { host : s
    , once : Dict String (Value s)
    }


type alias M s a =
    St s -> Result Error ( a, St s )


type alias Program s =
    { clauses : Dict String (List Clause)
    , host : Dict String (Value s)
    }



-- RUNNING THINGS IN ORDER


succeed : a -> M s a
succeed value state =
    Ok ( value, state )


refuse : String -> M s a
refuse message _ =
    Err (Refused message)


broken : String -> M s a
broken message _ =
    Err (Broken ("mooi: " ++ message))


andThen : (a -> M s b) -> M s a -> M s b
andThen next first state =
    case first state of
        Ok ( value, after ) ->
            next value after

        Err why ->
            Err why


map : (a -> b) -> M s a -> M s b
map function first state =
    case first state of
        Ok ( value, after ) ->
            Ok ( function value, after )

        Err why ->
            Err why


{-| Each in turn, first to last, keeping the answers.
-}
traverse : (a -> M s b) -> List a -> M s (List b)
traverse step items state =
    traverseHelp step items [] state


traverseHelp : (a -> M s b) -> List a -> List b -> M s (List b)
traverseHelp step items done state =
    case items of
        [] ->
            Ok ( List.reverse done, state )

        item :: rest ->
            case step item state of
                Ok ( answer, after ) ->
                    traverseHelp step rest (answer :: done) after

                Err why ->
                    Err why


each : (a -> M s b) -> List a -> M s ()
each step items state =
    case items of
        [] ->
            Ok ( (), state )

        item :: rest ->
            case step item state of
                Ok ( _, after ) ->
                    each step rest after

                Err why ->
                    Err why


fold : (b -> a -> M s b) -> b -> List a -> M s b
fold step soFar items state =
    case items of
        [] ->
            Ok ( soFar, state )

        item :: rest ->
            case step soFar item state of
                Ok ( next, after ) ->
                    fold step next rest after

                Err why ->
                    Err why


-- VALUES


{-| mooi has one missing value; numbers, strings and truth values are the
same when they are equal. A list or a record is the same as itself: here,
as one of the same contents (the host's language tells two apart by where
they were made, which this one cannot; the equations compare only names,
numbers and the missing value).
-}
same : Value s -> Value s -> Bool
same left right =
    case ( left, right ) of
        ( Null, Null ) ->
            True

        ( Bool this, Bool that ) ->
            this == that

        ( Num this, Num that ) ->
            this == that

        ( Str this, Str that ) ->
            this == that

        ( List these, List those ) ->
            allSame these those

        ( Rec these, Rec those ) ->
            Dict.keys these == Dict.keys those && allSame (Dict.values these) (Dict.values those)

        _ ->
            False


{-| Whether two lists are as long as each other and the same, item for item.
-}
allSame : List (Value s) -> List (Value s) -> Bool
allSame these those =
    List.length these == List.length those && List.all identity (List.map2 same these those)


isNull : Value s -> Bool
isNull value =
    case value of
        Null ->
            True

        _ ->
            False


truthy : Value s -> Bool
truthy value =
    case value of
        Null ->
            False

        Bool truth ->
            truth

        Num number ->
            not (number == 0 || isNaN number)

        Str text ->
            text /= ""

        _ ->
            True


{-| A value as text, as the host's language writes one.
-}
toStr : Value s -> String
toStr value =
    case value of
        Null ->
            "null"

        Bool True ->
            "true"

        Bool False ->
            "false"

        Num number ->
            String.fromFloat number

        Str text ->
            text

        List items ->
            String.join "," (List.map itemToStr items)

        Rec _ ->
            "{…}"

        Fn _ ->
            "a function"


{-| An item of a list as text. The host's language writes nothing for one
that is missing, where by itself it writes "null".
-}
itemToStr : Value s -> String
itemToStr item =
    if isNull item then
        ""

    else
        toStr item


{-| What kind of node a value is, if it is one: a node is a record with a
`kind`.
-}
tagOf : Value s -> Maybe String
tagOf value =
    case value of
        Rec fields ->
            kindOf fields

        _ ->
            Nothing


{-| The kind of node a record's fields make it, if they make it one.
-}
kindOf : Dict String (Value s) -> Maybe String
kindOf fields =
    case Dict.get "kind" fields of
        Just (Str kind) ->
            Just kind

        _ ->
            Nothing


{-| The same value, for a program with another host. Numbers, text, lists
and records are plain data and go as they are. A function belongs to the
host it was made for, and goes as the missing value.
-}
plain : Value a -> Value b
plain value =
    case value of
        Null ->
            Null

        Bool truth ->
            Bool truth

        Num number ->
            Num number

        Str text ->
            Str text

        List items ->
            List (List.map plain items)

        Rec fields ->
            Rec (Dict.map (\_ inner -> plain inner) fields)

        Fn _ ->
            Null


describe : Value s -> String
describe value =
    case value of
        Rec _ ->
            Maybe.withDefault "{…}" (tagOf value)

        List items ->
            "[" ++ String.fromInt (List.length items) ++ "]"

        _ ->
            toStr value


-- FUNCTIONS


{-| Apply a function to one argument. Applied short of its arity it gives
back a function of the arguments still owed; a function of no arguments (a
cell's `get`) is called by applying it to anything.
-}
apply : Value s -> Value s -> M s (Value s)
apply applied argument =
    case applied of
        Fn function ->
            if List.length function.given + 1 >= function.arity then
                function.withAll (List.reverse (argument :: function.given))

            else
                -- written out whole: a record update copies field by field, and
                -- every call with two arguments or more comes through here
                succeed (Fn { arity = function.arity, given = argument :: function.given, withAll = function.withAll })

        _ ->
            broken ("applying a non-function (" ++ describe applied ++ ")")


call : Value s -> List (Value s) -> M s (Value s)
call function arguments =
    fold apply function arguments


{-| A function of so many arguments, given none of them yet.
-}
curried : Int -> (List (Value s) -> M s (Value s)) -> Value s
curried arity withAll =
    Fn { arity = arity, given = [], withAll = withAll }


{-| Host functions, by how many arguments they take.
-}
fn0 : M s (Value s) -> Value s
fn0 answer =
    curried 0 (\_ -> answer)


fn1 : (Value s -> M s (Value s)) -> Value s
fn1 function =
    curried 1
        (\arguments ->
            case arguments of
                first :: _ ->
                    function first

                _ ->
                    broken "a function was given no argument"
        )


fn2 : (Value s -> Value s -> M s (Value s)) -> Value s
fn2 function =
    curried 2
        (\arguments ->
            case arguments of
                first :: second :: _ ->
                    function first second

                _ ->
                    broken "a function of two was given fewer"
        )


fn3 : (Value s -> Value s -> Value s -> M s (Value s)) -> Value s
fn3 function =
    curried 3
        (\arguments ->
            case arguments of
                first :: second :: third :: _ ->
                    function first second third

                _ ->
                    broken "a function of three was given fewer"
        )


pure1 : (Value s -> Value s) -> Value s
pure1 function =
    fn1 (\first -> succeed (function first))


pure2 : (Value s -> Value s -> Value s) -> Value s
pure2 function =
    fn2 (\first second -> succeed (function first second))


pure3 : (Value s -> Value s -> Value s -> Value s) -> Value s
pure3 function =
    fn3 (\first second third -> succeed (function first second third))



-- LOADING


{-| A program: the text's definitions, with what the host supplies. A
definition shadows a host name.
-}
load : String -> Dict String (Value s) -> Result String (Program s)
load source host =
    Mooi.Parse.parse source
        |> Result.map clausesByName
        |> Result.andThen evenArity
        |> Result.andThen (asHeaded (Mooi.Lex.headings source))
        |> Result.map (\clauses -> { clauses = clauses, host = host })


{-| Every clause of each name, in the order written: a name's clauses need
not stand together in the text.
-}
clausesByName : List Mooi.Parse.Definition -> Dict String (List Clause)
clausesByName definitions =
    List.foldl withClauses Dict.empty definitions


withClauses : Mooi.Parse.Definition -> Dict String (List Clause) -> Dict String (List Clause)
withClauses definition clauses =
    let
        earlier =
            Maybe.withDefault [] (Dict.get definition.name clauses)
    in
    Dict.insert definition.name (earlier ++ definition.clauses) clauses


{-| The clauses, if those of each name all take as many arguments.
-}
evenArity : Dict String (List Clause) -> Result String (Dict String (List Clause))
evenArity clauses =
    case Dict.keys (Dict.filter (\_ ofOneName -> uneven ofOneName) clauses) of
        name :: _ ->
            Err ("mooi: clauses of '" ++ name ++ "' differ in arity")

        [] ->
            Ok clauses


{-| The clauses, if each name that has a heading takes as many arguments as
its heading says.
-}
asHeaded : List { name : String, takes : Int } -> Dict String (List Clause) -> Result String (Dict String (List Clause))
asHeaded headings clauses =
    case List.filterMap (brokenPromise clauses) headings of
        why :: _ ->
            Err why

        [] ->
            Ok clauses


brokenPromise : Dict String (List Clause) -> { name : String, takes : Int } -> Maybe String
brokenPromise clauses heading =
    case Dict.get heading.name clauses of
        Just ofTheName ->
            if arityOf ofTheName == heading.takes then
                Nothing

            else
                Just
                    ("mooi: the heading of '"
                        ++ heading.name
                        ++ "' says it takes "
                        ++ String.fromInt heading.takes
                        ++ ", and its clauses take "
                        ++ String.fromInt (arityOf ofTheName)
                    )

        Nothing ->
            Nothing


uneven : List Clause -> Bool
uneven clauses =
    List.any (\clause -> List.length clause.pats /= arityOf clauses) clauses


arityOf : List Clause -> Int
arityOf clauses =
    case clauses of
        first :: _ ->
            List.length first.pats

        [] ->
            0


{-| What a name means at the top of a program: what the text defines it to
be, or else what the host supplies.
-}
global : Program s -> String -> M s (Value s)
global program name =
    case Dict.get name program.clauses of
        Just clauses ->
            if arityOf clauses == 0 then
                constant program name clauses

            else
                succeed (curried (arityOf clauses) (tryClauses program name clauses))

        Nothing ->
            case Dict.get name program.host of
                Just supplied ->
                    succeed supplied

                Nothing ->
                    broken ("unbound '" ++ name ++ "'")


{-| A definition with no parameters is a value, computed once, on first
use.
-}
constant : Program s -> String -> List Clause -> M s (Value s)
constant program name clauses state =
    case Dict.get name state.once of
        Just computed ->
            Ok ( computed, state )

        Nothing ->
            tryClauses program name clauses [] state
                |> Result.map (\( value, after ) -> ( value, { after | once = Dict.insert name value after.once } ))


{-| The first clause whose patterns fit the arguments and whose guard holds.
-}
tryClauses : Program s -> String -> List Clause -> List (Value s) -> M s (Value s)
tryClauses program name clauses arguments =
    case clauses of
        [] ->
            broken ("no clause of '" ++ name ++ "' matches (" ++ String.join ", " (List.map describe arguments) ++ ")")

        clause :: rest ->
            case ( matchAll clause.pats arguments Dict.empty, clause.guard ) of
                ( Nothing, _ ) ->
                    tryClauses program name rest arguments

                ( Just env, Nothing ) ->
                    eval program env clause.body

                ( Just env, Just guard ) ->
                    eval program env guard
                        |> andThen
                            (\holds ->
                                if truthy holds then
                                    eval program env clause.body

                                else
                                    tryClauses program name rest arguments
                            )



-- MATCHING


type alias Env s =
    Dict String (Value s)


{-| Patterns against values, one for one. Where the values run out, the
patterns left are matched against the missing value; where the patterns
run out, the values left are not looked at.
-}
matchAll : List Pat -> List (Value s) -> Env s -> Maybe (Env s)
matchAll pats values env =
    case ( pats, values ) of
        ( [], _ ) ->
            Just env

        ( pat :: laterPats, value :: laterValues ) ->
            match pat value env |> Maybe.andThen (matchAll laterPats laterValues)

        ( pat :: laterPats, [] ) ->
            match pat Null env |> Maybe.andThen (matchAll laterPats [])


{-| The environment with what a pattern names in a value added, if the
value is of the pattern's shape.
-}
match : Pat -> Value s -> Env s -> Maybe (Env s)
match pat value env =
    case pat of
        PWild ->
            Just env

        PVar name ->
            Just (Dict.insert name value env)

        PAs name inner ->
            match inner value (Dict.insert name value env)

        PLit lit ->
            if same value (literal lit) then
                Just env

            else
                Nothing

        PNode kind fieldPats ->
            case value of
                Rec fields ->
                    matchNode kind fieldPats fields env

                _ ->
                    Nothing

        PList itemPats rest ->
            case value of
                List items ->
                    matchList itemPats rest items env

                _ ->
                    Nothing


{-| A node's pattern fits a record of its kind, each of whose named fields
fits the pattern given for it.
-}
matchNode : String -> List ( String, Pat ) -> Dict String (Value s) -> Env s -> Maybe (Env s)
matchNode kind fieldPats fields env =
    if isKind kind fields then
        matchFields fieldPats fields env

    else
        Nothing


{-| A field the record does not have is matched as the missing value.
-}
matchFields : List ( String, Pat ) -> Dict String (Value s) -> Env s -> Maybe (Env s)
matchFields fieldPats fields env =
    case fieldPats of
        [] ->
            Just env

        ( name, pat ) :: later ->
            match pat (Maybe.withDefault Null (Dict.get name fields)) env
                |> Maybe.andThen (matchFields later fields)


{-| A list's pattern fits a list of as many items as it has patterns, each
fitting its own. If it names the rest (`[first, ...others]`), the list may
be longer, and what is left over is bound to that name.
-}
matchList : List Pat -> Maybe String -> List (Value s) -> Env s -> Maybe (Env s)
matchList itemPats rest items env =
    let
        wanted =
            List.length itemPats
    in
    case rest of
        Nothing ->
            if List.length items == wanted then
                matchAll itemPats items env

            else
                Nothing

        Just name ->
            if List.length items >= wanted then
                matchAll itemPats items env
                    |> Maybe.map (Dict.insert name (List (List.drop wanted items)))

            else
                Nothing


{-| Whether a record is a node of this kind. Every equation tried asks it
of every node pattern, so the names are compared as two strings, which
costs less than `kindOf fields == Just name`.
-}
isKind : String -> Dict String (Value s) -> Bool
isKind name fields =
    case kindOf fields of
        Just kind ->
            kind == name

        Nothing ->
            False


literal : Lit -> Value s
literal lit =
    case lit of
        LNull ->
            Null

        LBool truth ->
            Bool truth

        LNum number ->
            Num number

        LStr text ->
            Str text



-- EVALUATING


eval : Program s -> Env s -> Expr -> M s (Value s)
eval program env expr =
    case expr of
        Lit lit ->
            succeed (literal lit)

        Var name ->
            case Dict.get name env of
                Just bound ->
                    succeed bound

                Nothing ->
                    global program name

        Field record name ->
            eval program env record |> andThen (field name)

        ListOf items ->
            traverse (eval program env) items |> map List

        Record kind inits ->
            fold (withField program env) (ofKind kind) inits |> map Rec

        App function argument ->
            eval program env function
                |> andThen (\applied -> eval program env argument |> andThen (apply applied))

        If condition whenTrue whenFalse ->
            eval program env condition
                |> andThen
                    (\holds ->
                        if truthy holds then
                            eval program env whenTrue

                        else
                            eval program env whenFalse
                    )

        Let bindings body ->
            fold (bind program) env bindings
                |> andThen (\inner -> eval program inner body)

        Lam pats body ->
            succeed (curried (List.length pats) (closure program env pats body))

        Bin op left right ->
            eval program env left
                |> andThen (\leftSide -> applyOperator program env op leftSide right)


{-| A field of a record. What is not a record has no fields, and to ask one
of the missing value is a mistake.
-}
field : String -> Value s -> M s (Value s)
field name record =
    case record of
        Rec fields ->
            succeed (Maybe.withDefault Null (Dict.get name fields))

        Null ->
            broken ("'." ++ name ++ "' of null")

        _ ->
            succeed Null


{-| The fields a record starts with: a node's say what kind it is.
-}
ofKind : Maybe String -> Dict String (Value s)
ofKind kind =
    case kind of
        Just name ->
            Dict.singleton "kind" (Str name)

        Nothing ->
            Dict.empty


{-| A record's fields with one more set, or with all of another record's
(`...other`) set over them.
-}
withField : Program s -> Env s -> Dict String (Value s) -> FieldInit -> M s (Dict String (Value s))
withField program env fields init =
    case init of
        Named name expr ->
            eval program env expr |> map (\value -> Dict.insert name value fields)

        Spread expr ->
            eval program env expr |> map (\other -> Dict.union (fieldsOf other) fields)


fieldsOf : Value s -> Dict String (Value s)
fieldsOf value =
    case value of
        Rec fields ->
            fields

        _ ->
            Dict.empty


{-| The environment with one binding of a `let` added: each sees those
before it.
-}
bind : Program s -> Env s -> Binding -> M s (Env s)
bind program env binding =
    eval program env binding.value
        |> andThen
            (\value ->
                case match binding.pat value env of
                    Just bound ->
                        succeed bound

                    Nothing ->
                        broken "let pattern did not match"
            )


{-| What a lambda does with its arguments: its body, where it was written.
-}
closure : Program s -> Env s -> List Pat -> Expr -> List (Value s) -> M s (Value s)
closure program env pats body arguments =
    case matchAll pats arguments env of
        Just inner ->
            eval program inner body

        Nothing ->
            broken "lambda pattern did not match"


{-| An operator's answer, its left side known. The right side is evaluated
only if the answer needs it.
-}
applyOperator : Program s -> Env s -> String -> Value s -> Expr -> M s (Value s)
applyOperator program env op left right =
    case afterLeft op left of
        LeftIsTheAnswer ->
            succeed left

        RightIsTheAnswer ->
            eval program env right

        BothAreNeeded ->
            eval program env right |> andThen (strict op left)


{-| What is known of an operator's answer once its left side is.
-}
type AfterLeft
    = LeftIsTheAnswer
    | RightIsTheAnswer
    | BothAreNeeded


afterLeft : String -> Value s -> AfterLeft
afterLeft op left =
    case op of
        ";" ->
            RightIsTheAnswer

        "??" ->
            if isNull left then
                RightIsTheAnswer

            else
                LeftIsTheAnswer

        "||" ->
            if truthy left then
                LeftIsTheAnswer

            else
                RightIsTheAnswer

        "&&" ->
            if truthy left then
                RightIsTheAnswer

            else
                LeftIsTheAnswer

        _ ->
            BothAreNeeded


{-| The operators that evaluate both sides first.
-}
strict : String -> Value s -> Value s -> M s (Value s)
strict op left right =
    case ( op, left, right ) of
        ( "==", _, _ ) ->
            succeed (Bool (same left right))

        ( "!=", _, _ ) ->
            succeed (Bool (not (same left right)))

        ( "++", Str text, _ ) ->
            succeed (Str (text ++ toStr right))

        ( "++", List these, List those ) ->
            succeed (List (these ++ those))

        ( _, Num this, Num that ) ->
            onNumbers op this that

        _ ->
            broken ("operator " ++ op ++ " on " ++ describe left ++ " and " ++ describe right)


{-| The operators on two numbers.
-}
onNumbers : String -> Float -> Float -> M s (Value s)
onNumbers op left right =
    case op of
        "<" ->
            succeed (Bool (left < right))

        ">" ->
            succeed (Bool (left > right))

        "<=" ->
            succeed (Bool (left <= right))

        ">=" ->
            succeed (Bool (left >= right))

        "+" ->
            succeed (Num (left + right))

        "-" ->
            succeed (Num (left - right))

        "*" ->
            succeed (Num (left * right))

        "/" ->
            succeed (Num (left / right))

        _ ->
            broken ("operator " ++ op)


-- ASKING


{-| What a definition answers when it is given these arguments, for a host
that keeps no state of its own. Each asking starts from nothing: what an
earlier one computed is not kept.
-}
ask : Program () -> String -> List (Value ()) -> Result Error (Value ())
ask program name arguments =
    callNamed program name arguments { host = (), once = Dict.empty }
        |> Result.map Tuple.first


{-| A definition of a program, found by its name and given these arguments.
-}
callNamed : Program s -> String -> List (Value s) -> M s (Value s)
callNamed program name arguments =
    global program name |> andThen (\definition -> call definition arguments)

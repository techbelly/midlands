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
import Mooi.Parse
import Mooi.Syntax exposing (Clause, Expr(..), FieldInit(..), Lit(..), Pat(..))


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
succeed a st =
    Ok ( a, st )


refuse : String -> M s a
refuse msg _ =
    Err (Refused msg)


broken : String -> M s a
broken msg _ =
    Err (Broken ("mooi: " ++ msg))


andThen : (a -> M s b) -> M s a -> M s b
andThen next first st =
    case first st of
        Ok ( a, st1 ) ->
            next a st1

        Err e ->
            Err e


map : (a -> b) -> M s a -> M s b
map f first st =
    case first st of
        Ok ( a, st1 ) ->
            Ok ( f a, st1 )

        Err e ->
            Err e


{-| Each in turn, first to last, keeping the answers.
-}
traverse : (a -> M s b) -> List a -> M s (List b)
traverse f list st =
    traverseHelp f list [] st


traverseHelp : (a -> M s b) -> List a -> List b -> M s (List b)
traverseHelp f list done st =
    case list of
        [] ->
            Ok ( List.reverse done, st )

        x :: rest ->
            case f x st of
                Ok ( y, st1 ) ->
                    traverseHelp f rest (y :: done) st1

                Err e ->
                    Err e


each : (a -> M s b) -> List a -> M s ()
each f list st =
    case list of
        [] ->
            Ok ( (), st )

        x :: rest ->
            case f x st of
                Ok ( _, st1 ) ->
                    each f rest st1

                Err e ->
                    Err e


fold : (b -> a -> M s b) -> b -> List a -> M s b
fold f acc list st =
    case list of
        [] ->
            Ok ( acc, st )

        x :: rest ->
            case f acc x st of
                Ok ( next, st1 ) ->
                    fold f next rest st1

                Err e ->
                    Err e



-- VALUES


{-| mooi has one missing value; numbers, strings and truth values are the
same when they are equal. A list or a record is the same as itself: here,
as one of the same contents (the host's language tells two apart by where
they were made, which this one cannot; the equations compare only names,
numbers and the missing value).
-}
same : Value s -> Value s -> Bool
same a b =
    case ( a, b ) of
        ( Null, Null ) ->
            True

        ( Bool x, Bool y ) ->
            x == y

        ( Num x, Num y ) ->
            x == y

        ( Str x, Str y ) ->
            x == y

        ( List xs, List ys ) ->
            List.length xs == List.length ys && List.all identity (List.map2 same xs ys)

        ( Rec x, Rec y ) ->
            Dict.keys x == Dict.keys y && List.all identity (List.map2 same (Dict.values x) (Dict.values y))

        _ ->
            False


isNull : Value s -> Bool
isNull v =
    case v of
        Null ->
            True

        _ ->
            False


truthy : Value s -> Bool
truthy v =
    case v of
        Null ->
            False

        Bool b ->
            b

        Num n ->
            not (n == 0 || isNaN n)

        Str s ->
            s /= ""

        _ ->
            True


{-| A value as text, as the host's language writes one.
-}
toStr : Value s -> String
toStr v =
    case v of
        Null ->
            "null"

        Bool b ->
            if b then
                "true"

            else
                "false"

        Num n ->
            String.fromFloat n

        Str s ->
            s

        List xs ->
            String.join ","
                (List.map
                    (\x ->
                        if isNull x then
                            ""

                        else
                            toStr x
                    )
                    xs
                )

        Rec _ ->
            "{…}"

        Fn _ ->
            "a function"


{-| What kind of node a value is, if it is one: a node is a record with a
`kind`.
-}
tagOf : Value s -> Maybe String
tagOf v =
    case v of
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
plain v =
    case v of
        Null ->
            Null

        Bool b ->
            Bool b

        Num n ->
            Num n

        Str s ->
            Str s

        List xs ->
            List (List.map plain xs)

        Rec fields ->
            Rec (Dict.map (\_ x -> plain x) fields)

        Fn _ ->
            Null


describe : Value s -> String
describe v =
    case v of
        Rec _ ->
            Maybe.withDefault "{…}" (tagOf v)

        List xs ->
            "[" ++ String.fromInt (List.length xs) ++ "]"

        _ ->
            toStr v



-- FUNCTIONS


{-| Apply a function to one argument. Applied short of its arity it gives
back a function of the arguments still owed; a function of no arguments (a
cell's `get`) is called by applying it to anything.
-}
apply : Value s -> Value s -> M s (Value s)
apply f x =
    case f of
        Fn function ->
            if List.length function.given + 1 >= function.arity then
                function.withAll (List.reverse (x :: function.given))

            else
                -- written out whole: a record update copies field by field, and
                -- every call with two arguments or more comes through here
                succeed (Fn { arity = function.arity, given = x :: function.given, withAll = function.withAll })

        _ ->
            broken ("applying a non-function (" ++ describe f ++ ")")


call : Value s -> List (Value s) -> M s (Value s)
call f args =
    fold apply f args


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
fn1 f =
    curried 1
        (\args ->
            case args of
                a :: _ ->
                    f a

                _ ->
                    broken "a function was given no argument"
        )


fn2 : (Value s -> Value s -> M s (Value s)) -> Value s
fn2 f =
    curried 2
        (\args ->
            case args of
                a :: b :: _ ->
                    f a b

                _ ->
                    broken "a function of two was given fewer"
        )


fn3 : (Value s -> Value s -> Value s -> M s (Value s)) -> Value s
fn3 f =
    curried 3
        (\args ->
            case args of
                a :: b :: c :: _ ->
                    f a b c

                _ ->
                    broken "a function of three was given fewer"
        )


pure1 : (Value s -> Value s) -> Value s
pure1 f =
    fn1 (\a -> succeed (f a))


pure2 : (Value s -> Value s -> Value s) -> Value s
pure2 f =
    fn2 (\a b -> succeed (f a b))


pure3 : (Value s -> Value s -> Value s -> Value s) -> Value s
pure3 f =
    fn3 (\a b c -> succeed (f a b c))



-- LOADING


{-| A program: the text's definitions, with what the host supplies. A
definition shadows a host name.
-}
load : String -> Dict String (Value s) -> Result String (Program s)
load source host =
    Mooi.Parse.parse source
        |> Result.map clausesByName
        |> Result.andThen
            (\clauses ->
                case Dict.keys (Dict.filter (\_ ofOneName -> uneven ofOneName) clauses) of
                    name :: _ ->
                        Err ("mooi: clauses of '" ++ name ++ "' differ in arity")

                    [] ->
                        Ok { clauses = clauses, host = host }
            )


{-| Every clause of each name, in the order written: a name's clauses need
not stand together in the text.
-}
clausesByName : List Mooi.Parse.Definition -> Dict String (List Clause)
clausesByName definitions =
    List.foldl
        (\definition -> Dict.update definition.name (\earlier -> Just (Maybe.withDefault [] earlier ++ definition.clauses)))
        Dict.empty
        definitions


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
                Just v ->
                    succeed v

                Nothing ->
                    broken ("unbound '" ++ name ++ "'")


{-| A definition with no parameters is a value, computed once, on first
use.
-}
constant : Program s -> String -> List Clause -> M s (Value s)
constant program name clauses st =
    case Dict.get name st.once of
        Just v ->
            Ok ( v, st )

        Nothing ->
            tryClauses program name clauses [] st
                |> Result.map (\( v, st1 ) -> ( v, { st1 | once = Dict.insert name v st1.once } ))


{-| The first clause whose patterns fit the arguments and whose guard holds.
-}
tryClauses : Program s -> String -> List Clause -> List (Value s) -> M s (Value s)
tryClauses program name clauses args =
    case clauses of
        [] ->
            broken ("no clause of '" ++ name ++ "' matches (" ++ String.join ", " (List.map describe args) ++ ")")

        clause :: rest ->
            case ( matchAll clause.pats args Dict.empty, clause.guard ) of
                ( Nothing, _ ) ->
                    tryClauses program name rest args

                ( Just env, Nothing ) ->
                    eval program env clause.body

                ( Just env, Just guard ) ->
                    eval program env guard
                        |> andThen
                            (\holds ->
                                if truthy holds then
                                    eval program env clause.body

                                else
                                    tryClauses program name rest args
                            )



-- MATCHING


type alias Env s =
    Dict String (Value s)


matchAll : List Pat -> List (Value s) -> Env s -> Maybe (Env s)
matchAll pats values env =
    case ( pats, values ) of
        ( [], _ ) ->
            Just env

        ( p :: ps, v :: vs ) ->
            match p v env |> Maybe.andThen (matchAll ps vs)

        ( p :: ps, [] ) ->
            match p Null env |> Maybe.andThen (matchAll ps [])


match : Pat -> Value s -> Env s -> Maybe (Env s)
match pat v env =
    case pat of
        PWild ->
            Just env

        PVar name ->
            Just (Dict.insert name v env)

        PAs name inner ->
            match inner v (Dict.insert name v env)

        PLit lit ->
            if same v (literal lit) then
                Just env

            else
                Nothing

        PNode name fields ->
            case v of
                Rec has ->
                    if isKind name has then
                        List.foldl (\( f, sub ) so -> so |> Maybe.andThen (match sub (Maybe.withDefault Null (Dict.get f has)))) (Just env) fields

                    else
                        Nothing

                _ ->
                    Nothing

        PList items rest ->
            case v of
                List values ->
                    let
                        n =
                            List.length items
                    in
                    case rest of
                        Nothing ->
                            if List.length values == n then
                                matchAll items values env

                            else
                                Nothing

                        Just name ->
                            if List.length values >= n then
                                matchAll items (List.take n values) env |> Maybe.map (Dict.insert name (List (List.drop n values)))

                            else
                                Nothing

                _ ->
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

        LBool b ->
            Bool b

        LNum n ->
            Num n

        LStr s ->
            Str s



-- EVALUATING


eval : Program s -> Env s -> Expr -> M s (Value s)
eval program env expr =
    case expr of
        Lit lit ->
            succeed (literal lit)

        Var name ->
            case Dict.get name env of
                Just v ->
                    succeed v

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
                |> andThen (\f -> eval program env argument |> andThen (apply f))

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
                |> andThen
                    (\leftSide ->
                        case afterLeft op leftSide of
                            LeftIsTheAnswer ->
                                succeed leftSide

                            RightIsTheAnswer ->
                                eval program env right

                            BothAreNeeded ->
                                eval program env right |> andThen (strict op leftSide)
                    )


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
        Named name x ->
            eval program env x |> map (\v -> Dict.insert name v fields)

        Spread x ->
            eval program env x |> map (\v -> Dict.union (fieldsOf v) fields)


fieldsOf : Value s -> Dict String (Value s)
fieldsOf v =
    case v of
        Rec fields ->
            fields

        _ ->
            Dict.empty


{-| The environment with one binding of a `let` added: each sees those
before it.
-}
bind : Program s -> Env s -> ( Pat, Expr ) -> M s (Env s)
bind program env ( pat, x ) =
    eval program env x
        |> andThen
            (\v ->
                case match pat v env of
                    Just bound ->
                        succeed bound

                    Nothing ->
                        broken "let pattern did not match"
            )


{-| What a lambda does with its arguments: its body, where it was written.
-}
closure : Program s -> Env s -> List Pat -> Expr -> List (Value s) -> M s (Value s)
closure program env pats body args =
    case matchAll pats args env of
        Just inner ->
            eval program inner body

        Nothing ->
            broken "lambda pattern did not match"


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
strict op a b =
    case ( op, a, b ) of
        ( "==", _, _ ) ->
            succeed (Bool (same a b))

        ( "!=", _, _ ) ->
            succeed (Bool (not (same a b)))

        ( "++", Str x, _ ) ->
            succeed (Str (x ++ toStr b))

        ( "++", List xs, List ys ) ->
            succeed (List (xs ++ ys))

        ( _, Num x, Num y ) ->
            case op of
                "<" ->
                    succeed (Bool (x < y))

                ">" ->
                    succeed (Bool (x > y))

                "<=" ->
                    succeed (Bool (x <= y))

                ">=" ->
                    succeed (Bool (x >= y))

                "+" ->
                    succeed (Num (x + y))

                "-" ->
                    succeed (Num (x - y))

                "*" ->
                    succeed (Num (x * y))

                "/" ->
                    succeed (Num (x / y))

                _ ->
                    broken ("operator " ++ op)

        _ ->
            broken ("operator " ++ op ++ " on " ++ describe a ++ " and " ++ describe b)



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

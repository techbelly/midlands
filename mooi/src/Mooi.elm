module Mooi exposing
    ( Error(..), M, Program, St, Value(..)
    , load, global, call, apply, ask
    , succeed, refuse, broken, andThen, map, each, traverse, fold
    , same, truthy, isNull, toStr, describe, tagOf, plain
    , fn1, fn2, fn3, pure1, pure2, pure3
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
    | Fn Int (List (Value s)) (List (Value s) -> M s (Value s)) -- its arity, the arguments it has so far (latest first), and what it does with them all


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

        Fn _ _ _ ->
            "a function"


{-| What kind of node a value is, if it is one: a node is a record with a
`kind`.
-}
tagOf : Value s -> Maybe String
tagOf v =
    case v of
        Rec fields ->
            case Dict.get "kind" fields of
                Just (Str tag) ->
                    Just tag

                _ ->
                    Nothing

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

        Fn _ _ _ ->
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
        Fn arity sofar withAll ->
            if List.length sofar + 1 >= arity then
                withAll (List.reverse (x :: sofar))

            else
                succeed (Fn arity (x :: sofar) withAll)

        _ ->
            broken ("applying a non-function (" ++ describe f ++ ")")


call : Value s -> List (Value s) -> M s (Value s)
call f args =
    fold apply f args


{-| Host functions, by how many arguments they take.
-}
fn1 : (Value s -> M s (Value s)) -> Value s
fn1 f =
    Fn 1
        []
        (\args ->
            case args of
                a :: _ ->
                    f a

                _ ->
                    broken "a function was given no argument"
        )


fn2 : (Value s -> Value s -> M s (Value s)) -> Value s
fn2 f =
    Fn 2
        []
        (\args ->
            case args of
                a :: b :: _ ->
                    f a b

                _ ->
                    broken "a function of two was given fewer"
        )


fn3 : (Value s -> Value s -> Value s -> M s (Value s)) -> Value s
fn3 f =
    Fn 3
        []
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
load src host =
    Mooi.Parse.parse src
        |> Result.andThen
            (\defs ->
                let
                    clauses =
                        List.foldl (\( name, cs ) all -> Dict.update name (\had -> Just (Maybe.withDefault [] had ++ cs)) all) Dict.empty defs

                    uneven =
                        Dict.filter (\_ cs -> List.any (\c -> List.length c.pats /= arityOf cs) cs) clauses
                in
                case Dict.keys uneven of
                    name :: _ ->
                        Err ("mooi: clauses of '" ++ name ++ "' differ in arity")

                    [] ->
                        Ok { clauses = clauses, host = host }
            )


arityOf : List Clause -> Int
arityOf clauses =
    case clauses of
        c :: _ ->
            List.length c.pats

        [] ->
            0


{-| What a name means at the top of a program. A definition with no
parameters is a value, computed once on first use.
-}
global : Program s -> String -> M s (Value s)
global program name =
    case Dict.get name program.clauses of
        Just clauses ->
            if arityOf clauses == 0 then
                \st ->
                    case Dict.get name st.once of
                        Just v ->
                            Ok ( v, st )

                        Nothing ->
                            case run program name clauses [] st of
                                Ok ( v, st1 ) ->
                                    Ok ( v, { st1 | once = Dict.insert name v st1.once } )

                                Err e ->
                                    Err e

            else
                succeed (Fn (arityOf clauses) [] (run program name clauses))

        Nothing ->
            case Dict.get name program.host of
                Just v ->
                    succeed v

                Nothing ->
                    broken ("unbound '" ++ name ++ "'")


{-| The first clause whose patterns fit the arguments and whose guard holds.
-}
run : Program s -> String -> List Clause -> List (Value s) -> M s (Value s)
run program name clauses args =
    tryClauses program name clauses args


tryClauses : Program s -> String -> List Clause -> List (Value s) -> M s (Value s)
tryClauses program name clauses args =
    case clauses of
        [] ->
            broken ("no clause of '" ++ name ++ "' matches (" ++ String.join ", " (List.map describe args) ++ ")")

        c :: rest ->
            case matchAll c.pats args Dict.empty of
                Nothing ->
                    tryClauses program name rest args

                Just env ->
                    case c.guard of
                        Nothing ->
                            eval program env c.body

                        Just guard ->
                            eval program env guard
                                |> andThen
                                    (\ok ->
                                        if truthy ok then
                                            eval program env c.body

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
                    if tagged name has then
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


{-| Whether a record is a node of this name (`tagOf`, asked the way that
costs least: every equation tried asks it of every node pattern).
-}
tagged : String -> Dict String (Value s) -> Bool
tagged name fields =
    case Dict.get "kind" fields of
        Just (Str tag) ->
            tag == name

        _ ->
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

        Field of_ name ->
            eval program env of_
                |> andThen
                    (\o ->
                        case o of
                            Rec fields ->
                                succeed (Maybe.withDefault Null (Dict.get name fields))

                            Null ->
                                broken ("'." ++ name ++ "' of null")

                            _ ->
                                succeed Null
                    )

        ListOf items ->
            traverse (eval program env) items |> map List

        Record kind inits ->
            fold
                (\fields init ->
                    case init of
                        Named name x ->
                            eval program env x |> map (\v -> Dict.insert name v fields)

                        Spread x ->
                            eval program env x
                                |> map
                                    (\v ->
                                        case v of
                                            Rec more ->
                                                Dict.union more fields

                                            _ ->
                                                fields
                                    )
                )
                (case kind of
                    Just k ->
                        Dict.singleton "kind" (Str k)

                    Nothing ->
                        Dict.empty
                )
                inits
                |> map Rec

        App f x ->
            eval program env f
                |> andThen (\fv -> eval program env x |> andThen (\xv -> apply fv xv))

        If c t f ->
            eval program env c
                |> andThen
                    (\cv ->
                        if truthy cv then
                            eval program env t

                        else
                            eval program env f
                    )

        Let binds body ->
            fold
                (\inner ( pat, x ) ->
                    eval program inner x
                        |> andThen
                            (\v ->
                                case match pat v inner of
                                    Just bound ->
                                        succeed bound

                                    Nothing ->
                                        broken "let pattern did not match"
                            )
                )
                env
                binds
                |> andThen (\inner -> eval program inner body)

        Lam pats body ->
            succeed
                (Fn (List.length pats)
                    []
                    (\args ->
                        case matchAll pats args env of
                            Just inner ->
                                eval program inner body

                            Nothing ->
                                broken "lambda pattern did not match"
                    )
                )

        Bin op a b ->
            case op of
                ";" ->
                    eval program env a |> andThen (\_ -> eval program env b)

                "??" ->
                    eval program env a
                        |> andThen
                            (\av ->
                                if isNull av then
                                    eval program env b

                                else
                                    succeed av
                            )

                "||" ->
                    eval program env a
                        |> andThen
                            (\av ->
                                if truthy av then
                                    succeed av

                                else
                                    eval program env b
                            )

                "&&" ->
                    eval program env a
                        |> andThen
                            (\av ->
                                if truthy av then
                                    eval program env b

                                else
                                    succeed av
                            )

                _ ->
                    eval program env a
                        |> andThen (\av -> eval program env b |> andThen (\bv -> strict op av bv))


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
    (global program name |> andThen (\definition -> call definition arguments)) { host = (), once = Dict.empty }
        |> Result.map Tuple.first

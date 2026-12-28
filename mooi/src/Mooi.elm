module Mooi exposing
    ( Error(..)
    , M
    , Program
    , St
    , Value(..)
    , andThen
    , apply
    , ask
    , broken
    , call
    , callNamed
    , describe
    , each
    , fn0
    , fn1
    , fn2
    , fn3
    , fold
    , global
    , isNull
    , load
    , map
    , plain
    , pure1
    , pure2
    , pure3
    , refuse
    , same
    , succeed
    , tagOf
    , toStr
    , traverse
    , truthy
    )

import Dict exposing (Dict)
import Mooi.Heading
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


{-| Curried by its arity: it keeps the arguments it is given, latest first, until it has them all.
-}
type alias Function s =
    { arity : Int
    , given : List (Value s)
    , withAll : List (Value s) -> M s (Value s)
    }


{-| Why there is no answer: the host's `fail` refused the program, or something in it is broken.
-}
type Error
    = Refused String
    | Broken String


{-| The host's state, and the definitions without parameters computed so far (each is computed once).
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


{-| Whether two values are the same: lists and records by their contents, a function never.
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


itemToStr : Value s -> String
itemToStr item =
    if isNull item then
        ""

    else
        toStr item


{-| What kind of node a value is, if it is one: a node is a record with a `kind`.
-}
tagOf : Value s -> Maybe String
tagOf value =
    case value of
        Rec fields ->
            kindOf fields

        _ ->
            Nothing


kindOf : Dict String (Value s) -> Maybe String
kindOf fields =
    case Dict.get "kind" fields of
        Just (Str kind) ->
            Just kind

        _ ->
            Nothing


{-| The same value, for a program with another host; a function goes as the missing value.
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


{-| Applies a function to one argument; one of no arguments is called by applying it to anything.
-}
apply : Value s -> Value s -> M s (Value s)
apply applied argument =
    case applied of
        Fn function ->
            if List.length function.given + 1 >= function.arity then
                function.withAll (List.reverse (argument :: function.given))

            else
                succeed (Fn { arity = function.arity, given = argument :: function.given, withAll = function.withAll })

        _ ->
            broken ("applying a non-function (" ++ describe applied ++ ")")


call : Value s -> List (Value s) -> M s (Value s)
call function arguments =
    fold apply function arguments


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


{-| A program: the text's definitions, with what the host supplies; a definition shadows a host name.
-}
load : String -> Dict String (Value s) -> Result String (Program s)
load source host =
    Mooi.Parse.parse source
        |> Result.andThen
            (\text ->
                evenArity (clausesByName text.definitions)
                    |> Result.andThen (Mooi.Heading.kept (Mooi.Lex.headings source) text.notations)
            )
        |> Result.map (\clauses -> { clauses = clauses, host = host })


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


evenArity : Dict String (List Clause) -> Result String (Dict String (List Clause))
evenArity clauses =
    case Dict.keys (Dict.filter (\_ ofOneName -> uneven ofOneName) clauses) of
        name :: _ ->
            Err ("mooi: clauses of '" ++ name ++ "' differ in arity")

        [] ->
            Ok clauses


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


{-| What a name means at the top of a program: what the text defines, or else what the host supplies.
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


constant : Program s -> String -> List Clause -> M s (Value s)
constant program name clauses state =
    case Dict.get name state.once of
        Just computed ->
            Ok ( computed, state )

        Nothing ->
            tryClauses program name clauses [] state
                |> Result.map (\( value, after ) -> ( value, { after | once = Dict.insert name value after.once } ))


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


type alias Env s =
    Dict String (Value s)


{-| Patterns against values, one for one; a pattern left without a value is matched against Null.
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


matchNode : String -> List ( String, Pat ) -> Dict String (Value s) -> Env s -> Maybe (Env s)
matchNode kind fieldPats fields env =
    if isKind kind fields then
        matchFields fieldPats fields env

    else
        Nothing


matchFields : List ( String, Pat ) -> Dict String (Value s) -> Env s -> Maybe (Env s)
matchFields fieldPats fields env =
    case fieldPats of
        [] ->
            Just env

        ( name, pat ) :: later ->
            match pat (Maybe.withDefault Null (Dict.get name fields)) env
                |> Maybe.andThen (matchFields later fields)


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


closure : Program s -> Env s -> List Pat -> Expr -> List (Value s) -> M s (Value s)
closure program env pats body arguments =
    case matchAll pats arguments env of
        Just inner ->
            eval program inner body

        Nothing ->
            broken "lambda pattern did not match"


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


{-| What a definition answers to these arguments, for a host with no state; each asking starts afresh.
-}
ask : Program () -> String -> List (Value ()) -> Result Error (Value ())
ask program name arguments =
    callNamed program name arguments { host = (), once = Dict.empty }
        |> Result.map Tuple.first


callNamed : Program s -> String -> List (Value s) -> M s (Value s)
callNamed program name arguments =
    global program name |> andThen (\definition -> call definition arguments)

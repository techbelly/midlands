module Umgeni.Meaning exposing
    ( Domain, Cell, ProgramInfo, OpEntry, Meaning, Kernel
    , load, kernel, call, member, items, hostFunction
    )

{-| What Nile means, ready to be read.

The meaning is equations: values.mooi (records, broadcasting, lifting) and
nile.mooi (a kernel, its state, one token's step, statements, expressions).
The equations do not say what a number is, or what it is to emit a token.
They ask a `Domain` for that, and so they can be read more than one way:

  - with symbols (Umgeni.Staged), where a number is an expression and to
    emit is to write a statement down: what is left is IR, and the reading
    is the compiler's front end;
  - with numbers (Umgeni.Concrete), where a number is a number and to emit
    is to emit: the reading is an interpreter.

This module is what the two share: the domain's eleven questions, what the
equations may ask about the program (its types, operators and processes),
names bound to values, and the equations loaded with all of it.

-}

import Dict exposing (Dict)
import Mooi exposing (M, Value(..), andThen, fn1, fn2, fn3, pure1, pure2, pure3, succeed)
import Mooi.Prelude
import Nile.Ast as A
import Nile.Decode
import Nile.Encode
import Umgeni.Shape as Shape exposing (Shape, Stream)



-- THE DOMAIN


{-| Everything a reading must say. A scalar is whatever the reading takes a
number to be, held as a Mooi value; the equations pass scalars about and
never look inside one.
-}
type alias Domain s =
    { num : Float -> Value s -- a number written in the program
    , bin : String -> Value s -> Value s -> Value s -- add, sub, mul, div, lt, le, gt, ge, eq, ne, and, or
    , un : String -> Value s -> Value s -- neg, not, sqrt, floor, ceil
    , select : Value s -> Value s -> Value s -> Value s -- the second if the first is true, or else the third
    , share : String -> Value s -> M s (Value s) -- a value worked out once, here, under a name
    , cell : String -> Value s -> M s (Cell s) -- a variable that can be assigned (a primed state local)
    , branch : Value s -> M s () -> M s () -> M s () -- one thing done or another
    , emit : List (Value s) -> M s () -- `>>`
    , feed : List (Value s) -> M s () -- `<<`
    , state : Int -> Cell s -- one of the kernel's slots, kept from token to token
    , forward : Value s -> M s () -- a `⇒` mid-stream: the process becomes these stages
    }


type alias Cell s =
    { get : M s (Value s)
    , set : Value s -> M s ()
    }


{-| The domain as the equations call it: `D.num`, `D.emit`,
`(D.state i).get unit`.
-}
asValue : Domain s -> Value s
asValue domain =
    record
        [ ( "num", fn1 (\value -> number value |> Mooi.map domain.num) )
        , ( "bin", pure3 (\op a b -> domain.bin (text op) a b) )
        , ( "un", pure2 (\op a -> domain.un (text op) a) )
        , ( "select", pure3 domain.select )
        , ( "let", fn2 (\name value -> domain.share (text name) value) )
        , ( "cell", fn2 (\name initial -> domain.cell (text name) initial |> Mooi.map cellValue) )
        , ( "branch", fn3 (\condition then_ else_ -> done (domain.branch condition (doing then_) (doing else_))) )
        , ( "emit", fn1 (\values -> items values |> andThen (\list -> done (domain.emit list))) )
        , ( "feed", fn1 (\values -> items values |> andThen (\list -> done (domain.feed list))) )
        , ( "state", fn1 (\index -> number index |> Mooi.map (\i -> cellValue (domain.state (round i)))) )
        , ( "forward", fn1 (\stages -> done (domain.forward stages)) )
        ]


cellValue : Cell s -> Value s
cellValue cell =
    record
        [ ( "get", Fn 0 [] (\_ -> cell.get) )
        , ( "set", fn1 (\value -> done (cell.set value)) )
        ]


{-| A function of the equations, called for what it does.
-}
doing : Value s -> M s ()
doing f =
    Mooi.apply f Null |> Mooi.map (\_ -> ())


done : M s () -> M s (Value s)
done =
    Mooi.map (\_ -> Null)



-- THE BUILTIN OPERATORS, as Nile spells them


binary : Dict String String
binary =
    Dict.fromList [ ( "+", "add" ), ( "-", "sub" ), ( "×", "mul" ), ( "/", "div" ), ( "<", "lt" ), ( "≤", "le" ), ( ">", "gt" ), ( "≥", "ge" ), ( "=", "eq" ), ( "≠", "ne" ), ( "∧", "and" ), ( "∨", "or" ) ]


unary : Dict String String
unary =
    Dict.fromList [ ( "-_", "neg" ), ( "¬_", "not" ), ( "√_", "sqrt" ), ( "⌊_⌋", "floor" ), ( "⌈_⌉", "ceil" ) ]


{-| A builtin operator on scalars: the domain says what it comes to.
-}
prim : Domain s -> Value s -> Value s -> M s (Value s)
prim domain op args =
    case ( args, Dict.get (text op) binary, Dict.get (text op) unary ) of
        ( List [ a, b ], Just name, _ ) ->
            succeed (domain.bin name a b)

        ( List [ a ], _, Just name ) ->
            succeed (domain.un name a)

        _ ->
            Mooi.broken ("'" ++ text op ++ "' is not a builtin operator of so many arguments")



-- THE PROGRAM, as the equations ask about it


{-| A user operator: its parameters' shapes, its result's, and its body.
-}
type alias OpEntry =
    { params : List ( String, Shape )
    , result : Shape
    , body : A.Expr
    }


type alias ProgramInfo =
    { resolve : A.Type -> Result String Shape -- a type of the syntax tree, as a shape
    , ops : Dict String OpEntry -- the operators the program defines, by key
    , params : String -> Maybe (Result String (List Shape)) -- a process's parameters' shapes, one for each name
    }


{-| A host function that can refuse: its complaint is the program's fault,
not the compiler's.
-}
hostFunction : Result String (Value s) -> M s (Value s)
hostFunction r =
    case r of
        Ok v ->
            succeed v

        Err msg ->
            Mooi.refuse msg


program : ProgramInfo -> Value s
program info =
    let
        -- each operator as the equations take it, made once
        ops =
            Dict.map
                (\_ entry ->
                    record
                        [ ( "params", List (List.map (\( name, shape ) -> record [ ( "name", Str name ), ( "shape", Shape.encode shape ) ]) entry.params) )
                        , ( "result", Shape.encode entry.result )
                        , ( "body", Nile.Encode.expr entry.body )
                        ]
                )
                info.ops
    in
    record
        [ ( "type"
          , fn1
                (\t ->
                    hostFunction
                        (Result.fromMaybe "the semantics asked about something that is not a type" (Nile.Decode.type_ t)
                            |> Result.andThen info.resolve
                            |> Result.map Shape.encode
                        )
                )
          )
        , ( "op", pure1 (\key -> Maybe.withDefault Null (Dict.get (text key) ops)) )
        , ( "params"
          , fn1
                (\name ->
                    case info.params (text name) of
                        Just shapes ->
                            hostFunction (Result.map (\list -> List (List.map Shape.encode list)) shapes)

                        Nothing ->
                            succeed Null
                )
          )
        ]



-- NAMES BOUND TO VALUES


{-| An environment is a record, and binding a name makes a new one.
-}
environments : List ( String, Value s )
environments =
    [ ( "empty", Rec Dict.empty )
    , ( "bind"
      , pure3
            (\env name v ->
                case env of
                    Rec bound ->
                        Rec (Dict.insert (text name) v bound)

                    _ ->
                        env
            )
      )
    , ( "bindAll"
      , pure3
            (\env names values ->
                case ( env, names, values ) of
                    ( Rec bound, List ns, List vs ) ->
                        Rec (List.foldl (\( n, v ) so -> Dict.insert (text n) v so) bound (List.map2 Tuple.pair ns (vs ++ List.repeat (List.length ns) Null)))

                    _ ->
                        env
            )
      )
    , ( "bound"
      , pure2
            (\env name ->
                case env of
                    Rec bound ->
                        Bool (Dict.member (text name) bound)

                    _ ->
                        Bool False
            )
      )
    , ( "get"
      , pure2
            (\env name ->
                case env of
                    Rec bound ->
                        Maybe.withDefault Null (Dict.get (text name) bound)

                    _ ->
                        Null
            )
      )
    ]



-- THE EQUATIONS, LOADED


{-| Nile's meaning for one program, read by one domain.
-}
type alias Meaning s =
    Mooi.Program s


{-| values.mooi and nile.mooi, with what they cannot say themselves: the
domain, the program, the builtin operators, and environments.
-}
load : { values : String, nile : String } -> ProgramInfo -> Domain s -> Result String (Meaning s)
load sources info domain =
    Mooi.load (sources.values ++ "\n" ++ sources.nile)
        (Dict.union
            (Dict.fromList
                ([ ( "D", asValue domain )
                 , ( "P", program info )
                 , ( "R", Shape.encode Shape.Real )
                 , ( "primed", pure1 (\name -> Bool (String.endsWith "'" (text name))) )
                 , ( "builtin", pure1 (\op -> Bool (Dict.member (text op) binary || Dict.member (text op) unary)) )
                 , ( "prim", fn2 (prim domain) )
                 ]
                    ++ environments
                )
            )
            Mooi.Prelude.prelude
        )


call : Meaning s -> String -> List (Value s) -> M s (Value s)
call meaning name args =
    Mooi.global meaning name |> andThen (\f -> Mooi.call f args)


{-| What the equations make of a kernel: the values its state starts with,
and three functions, each to be called for what it does. The prologue is
done once, before any token; the step once for each token; the flush at
the end.
-}
type alias Kernel s =
    { initial : List (Value s)
    , prologue : Value s
    , step : Value s
    , flush : Value s
    }


{-| A kernel (as the equations take it: desugared syntax), with its
parameters bound to values, and its stream types.
-}
kernel : Meaning s -> { kernel : Value s, params : List ( String, Value s ), stream : Stream } -> M s (Kernel s)
kernel meaning context =
    call meaning
        "kernel"
        [ context.kernel
        , Rec (Dict.fromList context.params)
        , record [ ( "input", Shape.encode context.stream.input ), ( "output", Shape.encode context.stream.output ), ( "flush", Bool False ) ]
        ]
        |> andThen
            (\made ->
                member "initial" made
                    |> andThen items
                    |> andThen
                        (\initial ->
                            member "prologue" made
                                |> andThen
                                    (\prologue ->
                                        member "step" made
                                            |> andThen
                                                (\step ->
                                                    member "flush" made
                                                        |> Mooi.map (\flush -> { initial = initial, prologue = prologue, step = step, flush = flush })
                                                )
                                    )
                        )
            )



-- HELPERS


record : List ( String, Value s ) -> Value s
record fields =
    Rec (Dict.fromList fields)


text : Value s -> String
text v =
    case v of
        Str s ->
            s

        _ ->
            Mooi.toStr v


number : Value s -> M s Float
number v =
    case v of
        Num n ->
            succeed n

        _ ->
            Mooi.broken ("the semantics gave " ++ Mooi.describe v ++ " where a number should be")


member : String -> Value s -> M s (Value s)
member name v =
    case v of
        Rec has ->
            succeed (Maybe.withDefault Null (Dict.get name has))

        _ ->
            Mooi.broken ("the semantics gave no '" ++ name ++ "'")


items : Value s -> M s (List (Value s))
items v =
    case v of
        List values ->
            succeed values

        _ ->
            Mooi.broken "the semantics gave something that is not a list"

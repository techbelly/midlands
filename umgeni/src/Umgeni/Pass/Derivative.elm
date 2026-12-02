module Umgeni.Pass.Derivative exposing (derivative)

{-| A library as its own derivative.

A kernel works numbers out of numbers. Move one of the numbers going in a
little, and each number coming out moves so much for it: that is the
kernel's derivative, and it can be worked out alongside the numbers
themselves, an operation at a time. This pass rewrites every kernel to do
that, in n directions at once. A direction is one way for the stream to
move (a control point going right, say), and the host says what each one
is by the derivatives it puts in the tokens it sends.

So every expression becomes n + 1 expressions: its value, and how far the
value moves along each direction. The rules are the ones in a calculus
book, and there are six of them: + − × / negation and √. Everything else
stands still. A comparison, a truth value, ⌊ ⌋ and ⌈ ⌉ do not move
wherever they have a derivative at all, and a choice moves as the branch
that was taken moves.

Where a function has no derivative the answer says so: √ at 0 of something
that moves is ±∞, and what is worked out from that may be NaN. But √ of
what does not move is still, even at 0.

Much of a derivative is zero. A constant does not move, nor does a
parameter (the derivative is with respect to the stream), nor anything
made only of those. The rules leave out what would only add zero or
multiply by it, and a local that does not move gets no locals for its
derivatives.

Everything a kernel holds is n + 1 times as wide, laid out the same way: a
token's w values first, then each direction's w derivatives; state
likewise; and a local `x` has beside it `x#d0`, `x#d1`, … for the
directions it moves in. What each kind of statement becomes:

    let x = e       let x = e's value, then a let for each derivative that is not zero
    x' = e          each of the local's derivatives assigned, then the value
    state = e       each direction's slot set, then the value's
    >> and <<       the same, with a token as wide as said above
    if              the same, on the same condition

Since values keep their places in a token, a stage that only moves tokens
about (SortBy, GroupBy, Reverse, DupCat) is untouched: a key is where it
was. A ReduceBy that adds fields adds each direction's copy of them too,
a sum's derivative being the sum of the derivatives.

What comes out is ordinary IR, a kernel being a kernel however wide its
tokens, so the passes and back ends take it as they take anything.

Three things have no derivative here, and a process that uses one is
listed as unsupported with the reason: a ReduceBy by anything but + (the
derivative of a product or a minimum is not found field by field); DupZip
(it joins two tokens end to end, which is not the layout above); and a
process the host supplies (nobody knows its derivative).

-}

import Dict exposing (Dict)
import Set exposing (Set)
import Umgeni.Ir as Ir exposing (Kernel, Module, Process(..), ScalarExpr(..), Stage(..), Stmt(..))


{-| The module in n directions, and the processes left out of it. An error
is a mistake in the compiler: IR that reads a local before binding it.
-}
derivative : Int -> Module -> Result String { ir : Module, unsupported : List ( String, String ) }
derivative n m =
    let
        host =
            Set.fromList (List.map .name m.host)

        ofProcess process =
            case process of
                KernelProcess k ->
                    Result.map (\derived -> Has (KernelProcess derived)) (kernel n k)

                PipelineProcess p ->
                    case stages n host p.stages of
                        Ok derived ->
                            Ok (Has (PipelineProcess { p | stages = derived }))

                        Err reason ->
                            Ok (HasNone (Ir.processName process) reason)

                FusedProcess _ ->
                    Ok (HasNone (Ir.processName process) "the derivative is taken before fusion")
    in
    each ofProcess m.processes
        |> Result.map
            (\taken ->
                let
                    ( processes, unsupported ) =
                        dropUnmade (List.filterMap made taken) (List.filterMap refused taken)
                in
                { ir = { m | processes = processes, host = [] }, unsupported = unsupported }
            )


{-| A process's derivative, or the name of one that has none and why.
-}
type Taken
    = Has Process
    | HasNone String String


made : Taken -> Maybe Process
made taken =
    case taken of
        Has process ->
            Just process

        HasNone _ _ ->
            Nothing


refused : Taken -> Maybe ( String, String )
refused taken =
    case taken of
        Has _ ->
            Nothing

        HasNone name reason ->
            Just ( name, "no derivative: " ++ reason )


{-| A pipeline is only as good as its stages: one that names a process
with no derivative has none either, and so on outward until nothing more
goes.
-}
dropUnmade : List Process -> List ( String, String ) -> ( List Process, List ( String, String ) )
dropUnmade processes unsupported =
    let
        have =
            Set.fromList (List.map Ir.processName processes)

        missing process =
            case process of
                PipelineProcess p ->
                    List.filter (\name -> not (Set.member name have)) (stageNames p.stages)
                        |> List.head
                        |> Maybe.map (\name -> ( p.name, "no derivative: it uses '" ++ name ++ "', which has none" ))

                _ ->
                    Nothing

        gone =
            List.filterMap missing processes
    in
    if List.isEmpty gone then
        ( processes, unsupported )

    else
        dropUnmade (List.filter (\p -> missing p == Nothing) processes) (unsupported ++ gone)


stageNames : List Stage -> List String
stageNames =
    List.concatMap
        (\s ->
            case s of
                Named name _ ->
                    [ name ]

                DupCat a b ->
                    stageNames a ++ stageNames b

                DupZip a b ->
                    stageNames a ++ stageNames b

                _ ->
                    []
        )



-- PIPELINES: tokens keep their layout, so most stages stand


{-| The stages of a derivative pipeline, or why it has none.
-}
stages : Int -> Set String -> List Stage -> Result String (List Stage)
stages n host =
    each (stage n host)


stage : Int -> Set String -> Stage -> Result String Stage
stage n host s =
    case s of
        Named name _ ->
            if Set.member name host then
                Err ("'" ++ name ++ "' is the host's, and nobody knows its derivative")

            else
                Ok s

        ReduceBy width keys fields ->
            if List.all (\( _, op ) -> isSum op) fields then
                -- each direction's copy of a field is added as the field is
                Ok
                    (ReduceBy (width * (1 + n))
                        keys
                        (fields ++ List.concatMap (\j -> List.map (\( index, op ) -> ( j * width + index, op )) fields) (List.range 1 n))
                    )

            else
                Err "a ReduceBy by an operator other than + is not a reduction field by field"

        DupCat a b ->
            Result.map2 DupCat (stages n host a) (stages n host b)

        DupZip _ _ ->
            Err "DupZip joins two tokens end to end, which is not how a token carries its derivatives"

        _ ->
            Ok s


{-| A reduction's operator that adds what there is so far to the newcomer.
-}
isSum : ScalarExpr -> Bool
isSum op =
    case op of
        Bin "add" (Local _) (Local _) ->
            True

        _ ->
            False



-- KERNELS: every expression with its derivatives


{-| What is known of the kernel being rewritten.
-}
type alias Taking =
    { n : Int -- how many directions
    , name : String
    , inputWidth : Int -- of the kernel as it was: where a direction's copy of a token starts
    , stateWidth : Int
    , written : Set String -- locals assigned after they are bound
    }


kernel : Int -> Kernel -> Result String Kernel
kernel n k =
    let
        taking =
            { n = n
            , name = k.name
            , inputWidth = k.inputWidth
            , stateWidth = List.length k.stateInit
            , written = Set.fromList (List.filterMap assigned (Ir.allStmts (k.prologue ++ k.body ++ k.flush)))
            }
    in
    Result.map4
        (\stateInit prologue body flush ->
            { k
                | inputWidth = k.inputWidth * (1 + n)
                , outputWidth = k.outputWidth * (1 + n)
                , stateInit = stateInit
                , prologue = prologue
                , body = body
                , flush = flush
            }
        )
        (wide taking Dict.empty k.stateInit)
        (block taking Dict.empty k.prologue)
        (block taking Dict.empty k.body)
        (block taking Dict.empty k.flush)


assigned : Stmt -> Maybe String
assigned st =
    case st of
        Assign name _ ->
            Just name

        _ ->
            Nothing


{-| The locals bound so far, each with its derivatives.
-}
type alias Bound =
    Dict String Dual


{-| A block of statements. What a block binds is its own: a `let` inside a
branch of an `if` is not known after it.
-}
block : Taking -> Bound -> List Stmt -> Result String (List Stmt)
block taking outer stmts =
    List.foldl
        (\st so -> Result.andThen (\( done, bound ) -> statement taking bound st |> Result.map (\( new, next ) -> ( List.reverse new ++ done, next ))) so)
        (Ok ( [], outer ))
        stmts
        |> Result.map (Tuple.first >> List.reverse)


{-| What a statement becomes, and what is bound after it.
-}
statement : Taking -> Bound -> Stmt -> Result String ( List Stmt, Bound )
statement taking bound st =
    let
        unchanged new =
            ( new, bound )
    in
    case st of
        Let name e ->
            dual taking bound e
                |> Result.map
                    (\x ->
                        let
                            -- what does not move, and never will, needs no local to say so
                            still dx =
                                isZero dx && not (Set.member name taking.written)

                            moves =
                                List.indexedMap Tuple.pair x.d
                        in
                        ( Let name x.v :: List.filterMap (\( j, dx ) -> when (not (still dx)) (Let (moving name j) dx)) moves
                        , Dict.insert name
                            { v = Local name
                            , d =
                                List.map
                                    (\( j, dx ) ->
                                        if still dx then
                                            zero

                                        else
                                            Local (moving name j)
                                    )
                                    moves
                            }
                            bound
                        )
                    )

        Assign name e ->
            -- the derivatives first: they read the value as it was
            dual taking bound e
                |> Result.map (\x -> unchanged (List.indexedMap (\j dx -> Assign (moving name j) dx) x.d ++ [ Assign name x.v ]))

        SetState index e ->
            dual taking bound e
                |> Result.map (\x -> unchanged (List.indexedMap (\j dx -> SetState ((j + 1) * taking.stateWidth + index) dx) x.d ++ [ SetState index x.v ]))

        Emit values ->
            wide taking bound values |> Result.map (\token -> unchanged [ Emit token ])

        Feed values ->
            wide taking bound values |> Result.map (\token -> unchanged [ Feed token ])

        TailFeed values ->
            wide taking bound values |> Result.map (\token -> unchanged [ TailFeed token ])

        If cond then_ else_ ->
            Result.map2 (\thens elses -> unchanged [ If cond thens elses ]) (block taking bound then_) (block taking bound else_)

        Forward _ ->
            -- a mid-stream ⇒ is compiled away before a kernel is done
            Ok (unchanged [ st ])


{-| The local that holds how `name` moves along direction j.
-}
moving : String -> Int -> String
moving name j =
    name ++ "#d" ++ String.fromInt j


{-| So many scalars as a token, or as state, holds them: the values, then
each direction's derivatives.
-}
wide : Taking -> Bound -> List ScalarExpr -> Result String (List ScalarExpr)
wide taking bound values =
    each (dual taking bound) values
        |> Result.map
            (\duals ->
                List.map .v duals
                    ++ List.concat (List.foldr (\x directions -> List.map2 (::) x.d directions) (List.repeat taking.n []) duals)
            )


{-| An expression with its derivatives. A slot's derivatives are the slots
its direction's copies are in; a local's are what was bound with it.
-}
dual : Taking -> Bound -> ScalarExpr -> Result String Dual
dual taking bound e =
    let
        copies slot width index =
            { v = e, d = List.map (\j -> slot (j * width + index)) (List.range 1 taking.n) }
    in
    case e of
        Const _ ->
            Ok (constant taking.n e)

        Param _ ->
            Ok (constant taking.n e)

        Input index ->
            Ok (copies Input taking.inputWidth index)

        State index ->
            Ok (copies State taking.stateWidth index)

        Local name ->
            Dict.get name bound
                |> Result.fromMaybe ("derivative of '" ++ taking.name ++ "': '" ++ name ++ "' is read before it is bound")

        Bin op a b ->
            Result.map2 (binary taking.n op) (dual taking bound a) (dual taking bound b)

        Un op a ->
            Result.map (unary taking.n op) (dual taking bound a)

        Select cond then_ else_ ->
            Result.map3 select (dual taking bound cond) (dual taking bound then_) (dual taking bound else_)



-- THE RULES: a value and how far it moves along each direction


type alias Dual =
    { v : ScalarExpr
    , d : List ScalarExpr
    }


{-| What does not move.
-}
constant : Int -> ScalarExpr -> Dual
constant n v =
    { v = v, d = List.repeat n zero }


binary : Int -> String -> Dual -> Dual -> Dual
binary n op a b =
    let
        v =
            Bin op a.v b.v
    in
    case op of
        "add" ->
            { v = v, d = List.map2 add a.d b.d }

        "sub" ->
            { v = v, d = List.map2 sub a.d b.d }

        "mul" ->
            { v = v, d = List.map2 (\da db -> add (mul da b.v) (mul a.v db)) a.d b.d }

        "div" ->
            -- (a / b)' = (a' − (a / b) b') / b
            { v = v, d = List.map2 (\da db -> div (sub da (mul v db)) b.v) a.d b.d }

        _ ->
            constant n v


unary : Int -> String -> Dual -> Dual
unary n op a =
    let
        v =
            Un op a.v

        moved by =
            { v = v
            , d =
                List.map
                    (\da ->
                        if isZero da then
                            zero

                        else
                            by da
                    )
                    a.d
            }
    in
    case op of
        "neg" ->
            moved (Un "neg")

        "sqrt" ->
            -- (√a)' = a' / 2√a; and nothing, if a' turns out to be nothing as the code runs
            moved (\da -> Select (Bin "eq" da zero) zero (Bin "div" da (Bin "mul" (Const 2) v)))

        _ ->
            constant n v


{-| A choice moves as the branch taken moves.
-}
select : Dual -> Dual -> Dual -> Dual
select cond a b =
    { v = Select cond.v a.v b.v
    , d =
        List.map2
            (\da db ->
                if isZero da && isZero db then
                    zero

                else
                    Select cond.v da db
            )
            a.d
            b.d
    }


{-| The arithmetic of the rules, which leaves out what is known to be zero
before anything runs: a literal 0.
-}
zero : ScalarExpr
zero =
    Const 0


isZero : ScalarExpr -> Bool
isZero e =
    case e of
        Const value ->
            value == 0

        _ ->
            False


add : ScalarExpr -> ScalarExpr -> ScalarExpr
add x y =
    if isZero x then
        y

    else if isZero y then
        x

    else
        Bin "add" x y


sub : ScalarExpr -> ScalarExpr -> ScalarExpr
sub x y =
    if isZero y then
        x

    else
        Bin "sub" x y


mul : ScalarExpr -> ScalarExpr -> ScalarExpr
mul x y =
    if isZero x || isZero y then
        zero

    else
        Bin "mul" x y


div : ScalarExpr -> ScalarExpr -> ScalarExpr
div x y =
    if isZero x then
        zero

    else
        Bin "div" x y



-- HELPERS


{-| Each item's result in order, or the first reason there is none.
-}
each : (a -> Result e b) -> List a -> Result e (List b)
each f items =
    List.foldl (\item so -> Result.andThen (\done -> Result.map (\result -> result :: done) (f item)) so) (Ok []) items
        |> Result.map List.reverse


when : Bool -> a -> Maybe a
when condition item =
    if condition then
        Just item

    else
        Nothing

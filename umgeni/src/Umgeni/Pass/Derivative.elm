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
import Umgeni.Ir as Ir exposing (Kernel, Module, Process(..), Refusal, ScalarExpr(..), Stage(..), Stmt(..))
import Umgeni.Results as Results


{-| The library in so many directions, and the processes left out of it.
An error is a mistake in the compiler: IR that reads a local before
binding it.
-}
derivative : Int -> Module -> Result String { ir : Module, unsupported : List Refusal }
derivative directions library =
    let
        host =
            Set.fromList (List.map .name library.host)

        sorted taken =
            { processes = List.filterMap made taken, unsupported = List.filterMap refused taken }

        asLibrary derived =
            { ir = { library | processes = derived.processes, host = [] }, unsupported = derived.unsupported }
    in
    Results.traverse (process directions host) library.processes
        |> Result.map (\taken -> asLibrary (dropUnmade (sorted taken)))


{-| A process's derivative, or that it has none and why.
-}
type Taken
    = Has Process
    | HasNone Refusal


process : Int -> Set String -> Process -> Result String Taken
process directions host original =
    case original of
        KernelProcess alone ->
            Result.map (\derived -> Has (KernelProcess derived)) (kernel directions alone)

        PipelineProcess pipeline ->
            case stages directions host pipeline.stages of
                Ok derived ->
                    Ok (Has (PipelineProcess { pipeline | stages = derived }))

                Err reason ->
                    Ok (HasNone (noDerivative pipeline.name reason))

        FusedProcess fused ->
            Ok (HasNone (noDerivative fused.name "the derivative is taken before fusion"))


noDerivative : String -> String -> Refusal
noDerivative name reason =
    { name = name, reason = "no derivative: " ++ reason }


made : Taken -> Maybe Process
made taken =
    case taken of
        Has derived ->
            Just derived

        HasNone _ ->
            Nothing


refused : Taken -> Maybe Refusal
refused taken =
    case taken of
        Has _ ->
            Nothing

        HasNone refusal ->
            Just refusal


{-| The processes that have derivatives, and those that have none.
-}
type alias Derived =
    { processes : List Process
    , unsupported : List Refusal
    }


{-| A pipeline is only as good as its stages: one that names a process
with no derivative has none either, and so on outward until nothing more
goes.
-}
dropUnmade : Derived -> Derived
dropUnmade { processes, unsupported } =
    let
        have =
            Set.fromList (List.map Ir.processName processes)

        gone =
            List.filterMap (missing have) processes
    in
    if List.isEmpty gone then
        { processes = processes, unsupported = unsupported }

    else
        dropUnmade
            { processes = List.filter (\one -> missing have one == Nothing) processes
            , unsupported = unsupported ++ gone
            }


{-| A pipeline that names a process not among those there are, as the
refusal of it.
-}
missing : Set String -> Process -> Maybe Refusal
missing have one =
    case one of
        PipelineProcess pipeline ->
            List.filter (\name -> not (Set.member name have)) (stageNames pipeline.stages)
                |> List.head
                |> Maybe.map (\name -> noDerivative pipeline.name ("it uses '" ++ name ++ "', which has none"))

        _ ->
            Nothing


stageNames : List Stage -> List String
stageNames =
    let
        names one =
            case one of
                Named name _ ->
                    [ name ]

                DupCat a b ->
                    stageNames a ++ stageNames b

                DupZip a b ->
                    stageNames a ++ stageNames b

                _ ->
                    []
    in
    List.concatMap names



-- PIPELINES: tokens keep their layout, so most stages stand


{-| The stages of a derivative pipeline, or why it has none.
-}
stages : Int -> Set String -> List Stage -> Result String (List Stage)
stages directions host =
    Results.traverse (stage directions host)


stage : Int -> Set String -> Stage -> Result String Stage
stage directions host original =
    case original of
        Named name _ ->
            if Set.member name host then
                Err ("'" ++ name ++ "' is the host's, and nobody knows its derivative")

            else
                Ok original

        ReduceBy width keys fields ->
            if List.all (\( _, operator ) -> isSum operator) fields then
                Ok
                    (ReduceBy (width * (1 + directions))
                        keys
                        (List.concatMap (inCopy width fields) (List.range 0 directions))
                    )

            else
                Err "a ReduceBy by an operator other than + is not a reduction field by field"

        DupCat a b ->
            Result.map2 DupCat (stages directions host a) (stages directions host b)

        DupZip _ _ ->
            Err "DupZip joins two tokens end to end, which is not how a token carries its derivatives"

        _ ->
            Ok original


{-| A reduction's operator that adds what there is so far to the newcomer.
-}
isSum : ScalarExpr -> Bool
isSum operator =
    case operator of
        Bin "add" (Local _) (Local _) ->
            True

        _ ->
            False


{-| A sum's fields as they are in one copy of a token `width` wide: copy 0
is the values and copy j direction j's derivatives, and each direction's
copy of a field is added as the field is.
-}
inCopy : Int -> List ( Int, ScalarExpr ) -> Int -> List ( Int, ScalarExpr )
inCopy width fields copy =
    List.map (\( index, operator ) -> ( copy * width + index, operator )) fields



-- KERNELS: every expression with its derivatives


{-| What is known of the kernel being rewritten.
-}
type alias Taking =
    { directions : Int
    , name : String
    , inputWidth : Int -- of the kernel as it was: where a direction's copy of a token starts
    , stateWidth : Int
    , written : Set String -- locals assigned after they are bound
    }


kernel : Int -> Kernel -> Result String Kernel
kernel directions original =
    let
        everyStatement =
            Ir.allStmts (original.prologue ++ original.body ++ original.flush)

        taking =
            { directions = directions
            , name = original.name
            , inputWidth = original.inputWidth
            , stateWidth = List.length original.stateInit
            , written = Set.fromList (List.filterMap assigned everyStatement)
            }

        derived stateInit prologue body flush =
            { original
                | inputWidth = original.inputWidth * (1 + directions)
                , outputWidth = original.outputWidth * (1 + directions)
                , stateInit = stateInit
                , prologue = prologue
                , body = body
                , flush = flush
            }
    in
    Result.map4 derived
        (wide taking Dict.empty original.stateInit)
        (block taking Dict.empty original.prologue)
        (block taking Dict.empty original.body)
        (block taking Dict.empty original.flush)


assigned : Stmt -> Maybe String
assigned stmt =
    case stmt of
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
    Results.fold (next taking) { latestFirst = [], bound = outer } stmts
        |> Result.map (\written -> List.reverse written.latestFirst)


{-| A block as far as it is written, and what is bound by then.
-}
type alias Written =
    { latestFirst : List Stmt
    , bound : Bound
    }


next : Taking -> Stmt -> Written -> Result String Written
next taking stmt soFar =
    statement taking soFar.bound stmt
        |> Result.map (\( new, bound ) -> { latestFirst = List.reverse new ++ soFar.latestFirst, bound = bound })


{-| What a statement becomes, and what is bound after it.
-}
statement : Taking -> Bound -> Stmt -> Result String ( List Stmt, Bound )
statement taking bound stmt =
    let
        unchanged new =
            ( new, bound )

        -- the derivatives first: they read the value as it was
        derivativesThenValue assignAlong assign value =
            dual taking bound value
                |> Result.map (\x -> unchanged (List.indexedMap assignAlong x.d ++ [ assign x.v ]))
    in
    case stmt of
        Let name value ->
            Result.map (bind taking bound name) (dual taking bound value)

        Assign name value ->
            derivativesThenValue (\j -> Assign (moving name j)) (Assign name) value

        SetState index value ->
            derivativesThenValue (\j -> SetState (movingSlot taking index j)) (SetState index) value

        Emit values ->
            wide taking bound values |> Result.map (\token -> unchanged [ Emit token ])

        Feed values ->
            wide taking bound values |> Result.map (\token -> unchanged [ Feed token ])

        TailFeed values ->
            wide taking bound values |> Result.map (\token -> unchanged [ TailFeed token ])

        If condition then_ else_ ->
            Result.map2 (\thens elses -> unchanged [ If condition thens elses ])
                (block taking bound then_)
                (block taking bound else_)

        Forward _ ->
            -- a mid-stream ⇒ is compiled away before a kernel is done
            Ok (unchanged [ stmt ])


{-| `let x = e`: the value, then a `let` for each of its derivatives. One
that does not move, and never will, needs no local to say so.
-}
bind : Taking -> Bound -> String -> Dual -> ( List Stmt, Bound )
bind taking bound name x =
    let
        still dx =
            isZero dx && not (Set.member name taking.written)

        directions =
            List.indexedMap (\j dx -> { local = moving name j, moves = not (still dx), by = dx }) x.d

        derivativeAlong direction =
            if direction.moves then
                Local direction.local

            else
                zero
    in
    ( Let name x.v :: List.map (\direction -> Let direction.local direction.by) (List.filter .moves directions)
    , Dict.insert name { v = Local name, d = List.map derivativeAlong directions } bound
    )


{-| The local that holds how `name` moves along direction j, and the state
slot that holds how slot `index` does: each direction has a copy of the
state after the values.
-}
moving : String -> Int -> String
moving name j =
    name ++ "#d" ++ String.fromInt j


movingSlot : Taking -> Int -> Int -> Int
movingSlot taking index j =
    (j + 1) * taking.stateWidth + index


{-| So many scalars as a token, or as state, holds them: the values, then
each direction's derivatives.
-}
wide : Taking -> Bound -> List ScalarExpr -> Result String (List ScalarExpr)
wide taking bound values =
    Results.traverse (dual taking bound) values
        |> Result.map (\duals -> List.map .v duals ++ List.concat (byDirection taking.directions duals))


{-| Each direction's derivatives of every value, where what is to hand is
each value's derivatives along every direction.
-}
byDirection : Int -> List Dual -> List (List ScalarExpr)
byDirection directions duals =
    List.foldr (\x rest -> List.map2 (::) x.d rest) (List.repeat directions []) duals


{-| An expression with its derivatives. A slot's derivatives are the slots
its direction's copies are in; a local's are what was bound with it.
-}
dual : Taking -> Bound -> ScalarExpr -> Result String Dual
dual taking bound expression =
    let
        copies slot width index =
            { v = expression, d = List.map (\copy -> slot (copy * width + index)) (List.range 1 taking.directions) }

        unbound name =
            "derivative of '" ++ taking.name ++ "': '" ++ name ++ "' is read before it is bound"
    in
    case expression of
        Const _ ->
            Ok (constant taking.directions expression)

        Param _ ->
            Ok (constant taking.directions expression)

        Input index ->
            Ok (copies Input taking.inputWidth index)

        State index ->
            Ok (copies State taking.stateWidth index)

        Local name ->
            Result.fromMaybe (unbound name) (Dict.get name bound)

        Bin op a b ->
            Result.map2 (binary taking.directions op) (dual taking bound a) (dual taking bound b)

        Un op a ->
            Result.map (unary taking.directions op) (dual taking bound a)

        Select condition then_ else_ ->
            Result.map3 select (dual taking bound condition) (dual taking bound then_) (dual taking bound else_)



-- THE RULES: a value and how far it moves along each direction


{-| As in Umgeni.Dual, and in a calculus book: `v` is the value and `d` its
derivatives, one for each direction. In the rules below `a` and `b` are an
operator's operands, and `da` and `db` their derivatives along one
direction.
-}
type alias Dual =
    { v : ScalarExpr
    , d : List ScalarExpr
    }


{-| What does not move.
-}
constant : Int -> ScalarExpr -> Dual
constant directions v =
    { v = v, d = List.repeat directions zero }


binary : Int -> String -> Dual -> Dual -> Dual
binary directions op a b =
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
            constant directions v


unary : Int -> String -> Dual -> Dual
unary directions op a =
    let
        v =
            Un op a.v

        -- (√a)' = a' / 2√a; and nothing, if a' turns out to be nothing as the code runs
        ofRoot da =
            Select (Bin "eq" da zero) zero (Bin "div" da (Bin "mul" (Const 2) v))
    in
    case op of
        "neg" ->
            { v = v, d = List.map (whereItMoves (Un "neg")) a.d }

        "sqrt" ->
            { v = v, d = List.map (whereItMoves ofRoot) a.d }

        _ ->
            constant directions v


{-| A rule for a derivative, kept from one that is known to be zero: what
stands still goes on standing still.
-}
whereItMoves : (ScalarExpr -> ScalarExpr) -> ScalarExpr -> ScalarExpr
whereItMoves rule da =
    if isZero da then
        zero

    else
        rule da


{-| A choice moves as the branch taken moves.
-}
select : Dual -> Dual -> Dual -> Dual
select condition a b =
    let
        chosen da db =
            if isZero da && isZero db then
                zero

            else
                Select condition.v da db
    in
    { v = Select condition.v a.v b.v, d = List.map2 chosen a.d b.d }


{-| The arithmetic of the rules, which leaves out what is known to be zero
before anything runs: a literal 0.
-}
zero : ScalarExpr
zero =
    Const 0


isZero : ScalarExpr -> Bool
isZero expression =
    case expression of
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

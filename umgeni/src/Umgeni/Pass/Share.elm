module Umgeni.Pass.Share exposing (share)

{-| Sharing: what is worked out twice is worked out once and named.

Elaboration copies expressions freely. An operator's body is written out
at each use with the arguments' own trees in it; a guard or a broadcast
repeats an expression for every leaf of a record. This pass finds the
repeats and gives each a `let`.

Two expressions are the same if they are written the same and nothing they
read has changed between them. So each gets a key: its text, with every
state slot and every primed local marked by how many times it has been
assigned so far. A statement that assigns moves the mark on, and what is
read after it has another key from what was read before.

A `let` is placed just before the statement that first needs it, and is
known from there to the end of the block: inside an `if`, to the end of
that branch. An expression that repeats only across the two branches of an
`if` is worked out in each (it is not lifted above the `if`).

When a whole tree repeats, so does everything in it, and each part would
get a `let` of its own though the tree's `let` leaves it one reader. A
`let` is not free: a comparison given a name must become 1 or 0 and be
tested again. So, last, a shared `let` read exactly once is put back where
it is read.

-}

import Dict exposing (Dict)
import Umgeni.Ir as Ir exposing (Module, ScalarExpr(..), Statement(..))
import Umgeni.Lists exposing (mapThrough)


share : Module -> Module
share =
    Ir.mapKernels (Ir.mapRegions shareRegion)


shareRegion : List Statement -> List Statement
shareRegion statements =
    let
        counted =
            countStatements statements { counts = Dict.empty, marks = unassigned }

        ( shared, _ ) =
            nameStatements counted.counts statements { fresh = firstFree statements, scopes = [ Dict.empty ], marks = unassigned, pending = [] }
    in
    putBackSingleReads shared



-- KEYS: an expression as text, with what it reads marked


{-| How many times each thing that can be assigned has been, so far.
-}
type alias Marks =
    { locals : Dict String Int
    , state : Int
    }


unassigned : Marks
unassigned =
    { locals = Dict.empty, state = 0 }


after : Statement -> Marks -> Marks
after statement marks =
    case statement of
        Assign name _ ->
            { marks | locals = Dict.update name (\n -> Just (Maybe.withDefault 0 n + 1)) marks.locals }

        SetState _ _ ->
            { marks | state = marks.state + 1 }

        _ ->
            marks


{-| An expression with its key, and its operands with theirs.
-}
type Keyed
    = Keyed String ScalarExpr (List Keyed)


keyOf : Keyed -> String
keyOf (Keyed key _ _) =
    key


keyed : Marks -> ScalarExpr -> Keyed
keyed marks e =
    case e of
        Const value ->
            Keyed ("c" ++ String.fromFloat value) e []

        Param index ->
            Keyed ("p" ++ String.fromInt index) e []

        Input index ->
            Keyed ("i" ++ String.fromInt index) e []

        State index ->
            Keyed ("s" ++ String.fromInt index ++ "@" ++ String.fromInt marks.state) e []

        Local name ->
            Keyed ("l" ++ name ++ "@" ++ String.fromInt (Maybe.withDefault 0 (Dict.get name marks.locals))) e []

        Bin op a b ->
            let
                ( ka, kb ) =
                    ( keyed marks a, keyed marks b )
            in
            Keyed ("(" ++ keyOf ka ++ op ++ keyOf kb ++ ")") e [ ka, kb ]

        Un op a ->
            let
                ka =
                    keyed marks a
            in
            Keyed (op ++ "(" ++ keyOf ka ++ ")") e [ ka ]

        Select cond then_ else_ ->
            let
                ( kc, kt, kf ) =
                    ( keyed marks cond, keyed marks then_, keyed marks else_ )
            in
            Keyed ("?(" ++ keyOf kc ++ ";" ++ keyOf kt ++ ";" ++ keyOf kf ++ ")") e [ kc, kt, kf ]



-- FIRST: how often each operation occurs


type alias Counts =
    Dict String Int


{-| The counts so far, and the marks as they stand where the count has got
to.
-}
type alias Counting =
    { counts : Counts
    , marks : Marks
    }


countStatements : List Statement -> Counting -> Counting
countStatements statements start =
    List.foldl countStatement start statements


countStatement : Statement -> Counting -> Counting
countStatement statement counting =
    let
        withItsOwn =
            { counting | counts = List.foldl (\e -> countExpr (keyed counting.marks e)) counting.counts (Ir.statementExprs statement) }

        withItsBranches =
            case statement of
                If _ then_ else_ ->
                    countStatements else_ (countStatements then_ withItsOwn)

                _ ->
                    withItsOwn
    in
    { withItsBranches | marks = after statement withItsBranches.marks }


countExpr : Keyed -> Counts -> Counts
countExpr (Keyed key _ parts) counts =
    if List.isEmpty parts then
        counts

    else
        List.foldl countExpr counts parts
            |> Dict.update key (\n -> Just (Maybe.withDefault 0 n + 1))



-- SECOND: a `let` for each operation that occurs twice or more


type alias Naming =
    { fresh : Int -- the number of the next name
    , scopes : List (Dict String String) -- what has a name already, by key: this block's first, then each block around it
    , marks : Marks
    , pending : List Statement -- the `let`s made for the statement in hand, latest first: they go before it
    }


nameStatements : Counts -> List Statement -> Naming -> ( List Statement, Naming )
nameStatements counts statements start =
    mapThrough (nameStatement counts) statements start
        |> Tuple.mapFirst List.concat


{-| A statement with its expressions rewritten, after the `let`s they
needed.
-}
nameStatement : Counts -> Statement -> Naming -> ( List Statement, Naming )
nameStatement counts statement naming =
    let
        ( rewritten, withLets ) =
            rewrite counts statement naming
    in
    ( List.reverse withLets.pending ++ [ rewritten ]
    , { withLets | pending = [], marks = after statement withLets.marks }
    )


{-| A statement with its expressions rewritten, the `let`s they need left
pending. What an `if`'s branches name is theirs alone, and is forgotten
after it.
-}
rewrite : Counts -> Statement -> Naming -> ( Statement, Naming )
rewrite counts statement naming =
    let
        name e =
            nameExpr counts (keyed naming.marks e)

        one make e =
            Tuple.mapFirst make (name e naming)

        several make values =
            Tuple.mapFirst make (mapThrough name values naming)
    in
    case statement of
        Let local e ->
            one (Let local) e

        Assign local e ->
            one (Assign local) e

        SetState index e ->
            one (SetState index) e

        Emit values ->
            several Emit values

        Feed values ->
            several Feed values

        TailFeed values ->
            several TailFeed values

        Forward _ ->
            ( statement, naming )

        If cond then_ else_ ->
            let
                ( newCond, atIf ) =
                    name cond naming

                ( newThen, afterThen ) =
                    branch counts then_ atIf

                ( newElse, afterElse ) =
                    branch counts else_ afterThen
            in
            ( If newCond newThen newElse, afterElse )


{-| One branch of an `if`. A branch is a block of its own: the `let`s it
needs go inside it, and the names it gives end where it ends.
-}
branch : Counts -> List Statement -> Naming -> ( List Statement, Naming )
branch counts statements naming =
    nameStatements counts statements { naming | pending = [], scopes = Dict.empty :: naming.scopes }
        |> Tuple.mapSecond (\atItsEnd -> { atItsEnd | pending = naming.pending, scopes = naming.scopes })


{-| An expression with what repeats in it named. The `let`s it needs are
left pending.
-}
nameExpr : Counts -> Keyed -> Naming -> ( ScalarExpr, Naming )
nameExpr counts (Keyed key e parts) naming =
    if List.isEmpty parts then
        ( e, naming )

    else
        case named key naming.scopes of
            Just name ->
                ( Local name, naming )

            Nothing ->
                let
                    ( newParts, afterParts ) =
                        mapThrough (nameExpr counts) parts naming

                    rewritten =
                        withOperands e newParts
                in
                if Maybe.withDefault 0 (Dict.get key counts) >= 2 then
                    letFor key rewritten afterParts

                else
                    ( rewritten, afterParts )


{-| A new `let` for an expression, which is known by its key from here to
the end of the block.
-}
letFor : String -> ScalarExpr -> Naming -> ( ScalarExpr, Naming )
letFor key e naming =
    let
        name =
            "#cse" ++ String.fromInt naming.fresh
    in
    ( Local name
    , { naming
        | fresh = naming.fresh + 1
        , scopes = remember key name naming.scopes
        , pending = Let name e :: naming.pending
      }
    )


named : String -> List (Dict String String) -> Maybe String
named key scopes =
    List.head (List.filterMap (Dict.get key) scopes)


remember : String -> String -> List (Dict String String) -> List (Dict String String)
remember key name scopes =
    case scopes of
        here :: around ->
            Dict.insert key name here :: around

        [] ->
            [ Dict.singleton key name ]


{-| Names start past any the region already has, so the pass can be run
over what it made.
-}
firstFree : List Statement -> Int
firstFree statements =
    List.filterMap
        (\statement ->
            case statement of
                Let name _ ->
                    if isShared name then
                        String.toInt (String.dropLeft 4 name)

                    else
                        Nothing

                _ ->
                    Nothing
        )
        (Ir.allStatements statements)
        |> List.maximum
        |> Maybe.map ((+) 1)
        |> Maybe.withDefault 0


isShared : String -> Bool
isShared name =
    String.startsWith "#cse" name



-- THIRD: a shared `let` read once goes back to its reader


putBackSingleReads : List Statement -> List Statement
putBackSingleReads statements =
    Tuple.first (putBack (Ir.localReads statements) statements Dict.empty)


{-| The `let`s taken away so far, each with what it was bound to.
-}
type alias Taken =
    Dict String ScalarExpr


putBack : Dict String Int -> List Statement -> Taken -> ( List Statement, Taken )
putBack reads statements taken =
    mapThrough (putBackIn reads) statements taken
        |> Tuple.mapFirst List.concat


{-| A statement with what was taken away written back into it; or nothing,
for a shared `let` read once, which is taken away itself.
-}
putBackIn : Dict String Int -> Statement -> Taken -> ( List Statement, Taken )
putBackIn reads statement taken =
    case statement of
        Let name e ->
            if isShared name && Dict.get name reads == Just 1 then
                ( [], Dict.insert name (fill taken e) taken )

            else
                ( [ Let name (fill taken e) ], taken )

        If cond then_ else_ ->
            let
                ( newThen, afterThen ) =
                    putBack reads then_ taken

                ( newElse, afterElse ) =
                    putBack reads else_ afterThen
            in
            ( [ If (fill taken cond) newThen newElse ], afterElse )

        _ ->
            ( Ir.mapStatements (fill taken) [ statement ], taken )


{-| An expression with each `let` that was taken away written out where it
was read.
-}
fill : Taken -> ScalarExpr -> ScalarExpr
fill taken e =
    case e of
        Local name ->
            Maybe.withDefault e (Dict.get name taken)

        _ ->
            Ir.mapOperands (fill taken) e



-- HELPERS


withOperands : ScalarExpr -> List ScalarExpr -> ScalarExpr
withOperands e parts =
    case ( e, parts ) of
        ( Bin op _ _, [ a, b ] ) ->
            Bin op a b

        ( Un op _, [ a ] ) ->
            Un op a

        ( Select _ _ _, [ c, t, f ] ) ->
            Select c t f

        _ ->
            e

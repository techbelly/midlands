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
import Umgeni.Ir as Ir exposing (Module, ScalarExpr(..), Stmt(..))


share : Module -> Module
share =
    Ir.mapKernels (Ir.mapRegions shareRegion)


shareRegion : List Stmt -> List Stmt
shareRegion stmts =
    let
        ( counts, _ ) =
            countStmts stmts ( Dict.empty, unassigned )

        ( shared, _ ) =
            nameStmts counts stmts { fresh = firstFree stmts, scopes = [ Dict.empty ], marks = unassigned }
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


after : Stmt -> Marks -> Marks
after st marks =
    case st of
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


countStmts : List Stmt -> ( Counts, Marks ) -> ( Counts, Marks )
countStmts stmts start =
    List.foldl
        (\st ( counts, marks ) ->
            let
                own =
                    List.foldl (\e -> countExpr (keyed marks e)) counts (Ir.stmtExprs st)

                ( inside, marked ) =
                    case st of
                        If _ then_ else_ ->
                            countStmts else_ (countStmts then_ ( own, marks ))

                        _ ->
                            ( own, marks )
            in
            ( inside, after st marked )
        )
        start
        stmts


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
    }


nameStmts : Counts -> List Stmt -> Naming -> ( List Stmt, Naming )
nameStmts counts stmts start =
    List.foldl
        (\st ( done, naming ) ->
            let
                ( made, next ) =
                    nameStmt counts st naming
            in
            ( done ++ made, { next | marks = after st next.marks } )
        )
        ( [], start )
        stmts


{-| A statement with its expressions rewritten, after the `let`s they
needed.
-}
nameStmt : Counts -> Stmt -> Naming -> ( List Stmt, Naming )
nameStmt counts st naming =
    let
        one e make =
            let
                ( e2, ( next, lets ) ) =
                    nameExpr counts (keyed naming.marks e) ( naming, [] )
            in
            ( List.reverse lets ++ [ make e2 ], next )

        several values make =
            let
                ( values2, ( next, lets ) ) =
                    mapThrough (\e -> nameExpr counts (keyed naming.marks e)) values ( naming, [] )
            in
            ( List.reverse lets ++ [ make values2 ], next )
    in
    case st of
        Let name e ->
            one e (Let name)

        Assign name e ->
            one e (Assign name)

        SetState index e ->
            one e (SetState index)

        Emit values ->
            several values Emit

        Feed values ->
            several values Feed

        TailFeed values ->
            several values TailFeed

        Forward _ ->
            ( [ st ], naming )

        If cond then_ else_ ->
            let
                ( cond2, ( n1, lets ) ) =
                    nameExpr counts (keyed naming.marks cond) ( naming, [] )

                ( then2, n2 ) =
                    nameStmts counts then_ { n1 | scopes = Dict.empty :: n1.scopes }

                ( else2, n3 ) =
                    nameStmts counts else_ { n2 | scopes = Dict.empty :: n1.scopes }
            in
            ( List.reverse lets ++ [ If cond2 then2 else2 ], { n3 | scopes = n1.scopes } )


{-| An expression with what repeats in it named. The `let`s it needs are
gathered, latest first, to go before its statement.
-}
nameExpr : Counts -> Keyed -> ( Naming, List Stmt ) -> ( ScalarExpr, ( Naming, List Stmt ) )
nameExpr counts (Keyed key e parts) ( naming, lets ) =
    if List.isEmpty parts then
        ( e, ( naming, lets ) )

    else
        case named key naming.scopes of
            Just name ->
                ( Local name, ( naming, lets ) )

            Nothing ->
                let
                    ( parts2, ( n1, lets1 ) ) =
                        mapThrough (nameExpr counts) parts ( naming, lets )

                    rewritten =
                        withOperands e parts2
                in
                if Maybe.withDefault 0 (Dict.get key counts) >= 2 then
                    let
                        name =
                            "#cse" ++ String.fromInt n1.fresh
                    in
                    ( Local name
                    , ( { n1 | fresh = n1.fresh + 1, scopes = remember key name n1.scopes }, Let name rewritten :: lets1 )
                    )

                else
                    ( rewritten, ( n1, lets1 ) )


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
firstFree : List Stmt -> Int
firstFree stmts =
    List.filterMap
        (\st ->
            case st of
                Let name _ ->
                    if isShared name then
                        String.toInt (String.dropLeft 4 name)

                    else
                        Nothing

                _ ->
                    Nothing
        )
        (Ir.allStmts stmts)
        |> List.maximum
        |> Maybe.map ((+) 1)
        |> Maybe.withDefault 0


isShared : String -> Bool
isShared name =
    String.startsWith "#cse" name



-- THIRD: a shared `let` read once goes back to its reader


putBackSingleReads : List Stmt -> List Stmt
putBackSingleReads stmts =
    let
        reads =
            Ir.localReads stmts

        putBack list start =
            List.foldl
                (\st ( done, taken ) ->
                    case st of
                        Let name e ->
                            if isShared name && Dict.get name reads == Just 1 then
                                ( done, Dict.insert name (fill taken e) taken )

                            else
                                ( done ++ [ Let name (fill taken e) ], taken )

                        If cond then_ else_ ->
                            let
                                ( then2, t1 ) =
                                    putBack then_ taken

                                ( else2, t2 ) =
                                    putBack else_ t1
                            in
                            ( done ++ [ If (fill taken cond) then2 else2 ], t2 )

                        _ ->
                            ( done ++ Ir.mapStmts (fill taken) [ st ], taken )
                )
                ( [], start )
                list
    in
    Tuple.first (putBack stmts Dict.empty)


{-| An expression with each `let` that was taken away written out where it
was read.
-}
fill : Dict String ScalarExpr -> ScalarExpr -> ScalarExpr
fill taken e =
    case e of
        Local name ->
            Maybe.withDefault e (Dict.get name taken)

        _ ->
            Ir.mapOperands (fill taken) e



-- HELPERS


{-| Each item rewritten in order, each seeing what the one before left.
-}
mapThrough : (a -> s -> ( b, s )) -> List a -> s -> ( List b, s )
mapThrough f items start =
    List.foldl
        (\item ( done, state ) ->
            let
                ( made, next ) =
                    f item state
            in
            ( made :: done, next )
        )
        ( [], start )
        items
        |> Tuple.mapFirst List.reverse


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

module Umgeni.Substitute exposing (Family, Generator, assembleFamily, plainKernel)

{-| A `⇒` in the middle of a process, compiled away.

`⇒ S1 → … → Sn` replaces the running process with that pipeline, which
receives the rest of the input. A process with no ∀ (a generator) runs its
prologue and then removes itself: it emits a finite sequence and becomes the
identity. That makes every substitution gezira uses sayable in first-order
Nile:

  - Generators are calls. A generator's invocation is a frame token (a tag,
    then its arguments) fed back into one `gen` kernel that runs the tagged
    generator's body; recursion is the worklist that `<<` already is.
  - A stream process that substitutes `⇒ S1 → G2 → … → Gn` emits Gn…G2's
    frames and then becomes S1. Becoming is a write to state: the `head`
    kernel's state is which process it is, with each one's parameters and
    own state.

So a process with a mid-stream ⇒ compiles to the ordinary pipeline
`P#head → P#gen`, the head's own `>>` outputs travelling as frames tagged 0.

-}

import Dict exposing (Dict)
import Mooi exposing (Error(..))
import Umgeni.Ir as Ir exposing (Kernel, Pipeline, Process(..), ScalarExpr(..), Stage(..), Stmt(..))


type alias Generator =
    { name : String
    , paramWidth : Int
    , body : List Stmt -- its parameters are the frame's slots after the tag
    }


type alias Family =
    { root : String -- the process being compiled
    , paramWidth : Int
    , inputWidth : Int
    , outputWidth : Int
    , members : List Kernel -- stream processes it can become; the first is the root unless the root is a generator
    , generators : List Generator
    }


{-| A kernel that has no ⇒, as it must not: one that has is a mistake in
the elaborator, which should have compiled it as a family.
-}
plainKernel : Kernel -> Result Error Kernel
plainKernel k =
    if List.any hasForward [ k.prologue, k.body, k.flush ] then
        Err (Broken ("'" ++ k.name ++ "': a mid-stream ⇒ in a kernel not compiled as a family"))

    else
        Ok k


hasForward : List Stmt -> Bool
hasForward stmts =
    List.any
        (\s ->
            case s of
                Forward _ ->
                    True

                If _ t f ->
                    hasForward t || hasForward f

                _ ->
                    False
        )
        stmts


{-| Substitution chains (a member becoming a member becoming…) are inlined,
so they end somewhere: this deep.
-}
maxDepth : Int
maxDepth =
    8


pass : Float
pass =
    -1


c : Float -> ScalarExpr
c =
    Const


block : List Stmt -> Stmt
block stmts =
    If (c 1) stmts []


{-| if (tag = k0) … else if (tag = k1) …: one dispatch a token.
-}
dispatch : ScalarExpr -> List ( Float, List Stmt ) -> List Stmt
dispatch tag arms =
    List.foldr (\( key, stmts ) rest -> [ If (Bin "eq" tag (c key)) stmts rest ]) [] arms


{-| `⇒` ends the process, so nothing may follow it: it must be the last
statement of its block, in a block that is itself last, and so on outward.
-}
checkTail : String -> Bool -> List Stmt -> Result Error ()
checkTail where_ tail stmts =
    case stmts of
        [] ->
            Ok ()

        s :: rest ->
            let
                last =
                    tail && List.isEmpty rest
            in
            (case s of
                Forward _ ->
                    if last then
                        Ok ()

                    else
                        Err (Refused (where_ ++ ": statements follow a mid-stream ⇒"))

                If _ t f ->
                    checkTail where_ last t |> Result.andThen (\_ -> checkTail where_ last f)

                _ ->
                    Ok ()
            )
                |> Result.andThen (\_ -> checkTail where_ tail rest)


{-| The family laid out in the head kernel's state: slot 0 is which member
the process is (or that it has become the identity), then each member's
parameters and own state from its base; and in the frames the head emits:
slot 0 a tag (0: an output token; g: a call of generator g), then the
payload.
-}
type alias Layout =
    { family : Family
    , genIndex : Dict String Int
    , memberIndex : Dict String Int
    , frameWidth : Int
    , bases : List Int
    }


layoutOf : Family -> Layout
layoutOf f =
    { family = f
    , genIndex = Dict.fromList (List.indexedMap (\i g -> ( g.name, i + 1 )) f.generators)
    , memberIndex = Dict.fromList (List.indexedMap (\i m -> ( m.name, i )) f.members)
    , frameWidth = 1 + List.foldl max f.outputWidth (List.map .paramWidth f.generators)
    , bases =
        List.foldl (\m ( at, bases ) -> ( at + m.paramWidth + List.length m.stateInit, at :: bases )) ( 1, [] ) f.members
            |> Tuple.second
            |> List.reverse
    }


nth : Int -> List a -> Maybe a
nth i list =
    List.head (List.drop i list)


baseOf : Layout -> Int -> Int
baseOf layout mi =
    Maybe.withDefault 0 (nth mi layout.bases)


{-| A frame: its tag, the values, padded with zeros to the frame's width.
-}
frame : Layout -> Float -> List ScalarExpr -> List ScalarExpr
frame layout tag values =
    c tag :: values ++ List.repeat (layout.frameWidth - 1 - List.length values) (c 0)


{-| A generator's call as a frame; only a generator may be called this way.
-}
genFrame : Layout -> String -> ( String, List ScalarExpr ) -> Result Error (List ScalarExpr)
genFrame layout where_ ( name, args ) =
    case Dict.get name layout.genIndex of
        Just tag ->
            Ok (frame layout (toFloat tag) args)

        Nothing ->
            Err (Refused (where_ ++ ": '" ++ name ++ "' is not a generator, so only the first stage of a mid-stream ⇒ may name it"))


{-| Member mi's parameters and state as slots of the head's state.
-}
relocate : Layout -> Int -> Kernel -> ScalarExpr -> ScalarExpr
relocate layout mi member =
    Ir.mapLeaves
        (\leaf ->
            case leaf of
                Param index ->
                    State (baseOf layout mi + index)

                State index ->
                    State (baseOf layout mi + member.paramWidth + index)

                _ ->
                    leaf
        )


{-| What is being lowered, and the number the next become will have (for
the names of its temporaries and inlined locals).
-}
type alias Lowering a =
    Int -> Result Error ( a, Int )


inOrder : (a -> Lowering (List b)) -> List a -> Lowering (List b)
inOrder f list fresh =
    case list of
        [] ->
            Ok ( [], fresh )

        x :: rest ->
            f x fresh
                |> Result.andThen
                    (\( first, next ) ->
                        inOrder f rest next |> Result.map (\( more, last ) -> ( first ++ more, last ))
                    )


{-| Member mi's statements rewritten into the head's space: its slots
relocated, its emits as frames, each ⇒ as the generator frames it emits and
what it becomes. Inlined code gets new local names, so that it cannot shadow
the code it is spliced into; `atEnd` says the statements run at the end of
the stream, so a member become then is flushed at once.
-}
lower : Layout -> Int -> Bool -> Int -> (String -> String) -> List Stmt -> Lowering (List Stmt)
lower layout mi atEnd depth rename stmts =
    case nth mi layout.family.members of
        Nothing ->
            \_ -> Err (Broken "a family has no such member")

        Just member ->
            let
                rx e =
                    Ir.mapLeaves
                        (\leaf ->
                            case leaf of
                                Local name ->
                                    Local (rename name)

                                _ ->
                                    leaf
                        )
                        (relocate layout mi member e)

                where_ =
                    "'" ++ member.name ++ "' in '" ++ layout.family.root ++ "'"

                one s fresh =
                    case s of
                        Let name e ->
                            Ok ( [ Let (rename name) (rx e) ], fresh )

                        Assign name e ->
                            Ok ( [ Assign (rename name) (rx e) ], fresh )

                        SetState index e ->
                            Ok ( [ SetState (baseOf layout mi + member.paramWidth + index) (rx e) ], fresh )

                        Emit values ->
                            Ok ( [ Emit (frame layout 0 (List.map rx values)) ], fresh )

                        Feed values ->
                            Ok ( [ Feed (List.map rx values) ], fresh )

                        TailFeed values ->
                            Ok ( [ TailFeed (List.map rx values) ], fresh )

                        If cond t f ->
                            lower layout mi atEnd depth rename t fresh
                                |> Result.andThen
                                    (\( thens, next ) ->
                                        lower layout mi atEnd depth rename f next
                                            |> Result.map (\( elses, last ) -> ( [ If (rx cond) thens elses ], last ))
                                    )

                        Forward stages ->
                            forward layout where_ atEnd depth (List.map (Maybe.map (\( name, args ) -> ( name, List.map rx args ))) stages) fresh
            in
            inOrder one stmts


{-| `⇒ S1 → G2 → … → Gn`: the downstream generators' frames first, the last
stage first (the worklist runs them in order); then the head becomes S1, or
passes its input through when S1 is `(→)` or itself a generator.
-}
forward : Layout -> String -> Bool -> Int -> List (Maybe ( String, List ScalarExpr )) -> Lowering (List Stmt)
forward layout where_ atEnd depth stages fresh =
    if depth > maxDepth then
        Err (Refused (where_ ++ ": substitution chain too deep"))

    else
        case stages of
            [] ->
                Err (Broken (where_ ++ ": a mid-stream ⇒ names nothing"))

            head :: downstream ->
                List.foldl
                    (\stage so ->
                        case stage of
                            Nothing ->
                                so

                            Just g ->
                                Result.map2 (\out values -> out ++ [ Emit values ]) so (genFrame layout where_ g)
                    )
                    (Ok [])
                    (List.reverse downstream)
                    |> Result.andThen
                        (\out ->
                            case head of
                                Nothing ->
                                    Ok ( out ++ [ SetState 0 (c pass) ], fresh )

                                Just ( name, args ) ->
                                    if Dict.member name layout.genIndex then
                                        genFrame layout where_ ( name, args )
                                            |> Result.map (\values -> ( out ++ [ Emit values, SetState 0 (c pass) ], fresh ))

                                    else
                                        case Dict.get name layout.memberIndex of
                                            Nothing ->
                                                Err (Refused (where_ ++ ": unknown substitution target '" ++ name ++ "'"))

                                            Just ni ->
                                                become layout ni args atEnd depth fresh
                                                    |> Result.map (\( stmts, next ) -> ( out ++ stmts, next ))
                        )


{-| Become member ni: bind its parameters (by way of temporaries: the
arguments may read the very slots being overwritten), give its state its
first values, run its prologue; at the end of the stream it is flushed at
once too.
-}
become : Layout -> Int -> List ScalarExpr -> Bool -> Int -> Lowering (List Stmt)
become layout ni args atEnd depth fresh =
    case nth ni layout.family.members of
        Nothing ->
            Err (Broken "a family has no such member")

        Just m ->
            let
                n =
                    String.fromInt fresh

                temporary i =
                    "b#" ++ n ++ "#" ++ String.fromInt i

                inner x =
                    x ++ "#i" ++ n

                base =
                    baseOf layout ni
            in
            lower layout ni atEnd (depth + 1) inner m.prologue (fresh + 1)
                |> Result.andThen
                    (\( prologue, afterPrologue ) ->
                        (if atEnd then
                            lower layout ni True (depth + 1) inner m.flush afterPrologue |> Result.map (\( flush, last ) -> ( [ block flush ], last ))

                         else
                            Ok ( [], afterPrologue )
                        )
                            |> Result.map
                                (\( flushed, last ) ->
                                    ( List.indexedMap (\i a -> Let (temporary i) a) args
                                        ++ List.indexedMap (\i _ -> SetState (base + i) (Local (temporary i))) args
                                        ++ List.indexedMap (\i e -> SetState (base + m.paramWidth + i) (relocate layout ni m e)) m.stateInit
                                        ++ [ block prologue, SetState 0 (c (toFloat ni)) ]
                                        ++ flushed
                                    , last
                                    )
                                )
                    )


{-| A generator's ⇒ feeds its stages back first to last, so the worklist
runs them last to first.
-}
toFeeds : Layout -> String -> List Stmt -> Result Error (List Stmt)
toFeeds layout where_ stmts =
    List.foldr
        (\s rest ->
            case s of
                Forward stages ->
                    Result.map2 (++)
                        (List.foldr
                            (\stage so ->
                                case stage of
                                    Nothing ->
                                        so

                                    Just g ->
                                        Result.map2 (\values more -> Feed values :: more) (genFrame layout where_ g) so
                            )
                            (Ok [])
                            stages
                        )
                        rest

                If cond t f ->
                    Result.map3 (\thens elses more -> If cond thens elses :: more) (toFeeds layout where_ t) (toFeeds layout where_ f) rest

                _ ->
                    Result.map ((::) s) rest
        )
        (Ok [])
        stmts


assembleFamily : Family -> Result Error (List Process)
assembleFamily f =
    let
        layout =
            layoutOf f

        inputs =
            List.map Input (List.range 0 (f.inputWidth - 1))

        params =
            List.map Param (List.range 0 (f.paramWidth - 1))

        rootIsGenerator =
            Dict.member f.root layout.genIndex

        checked =
            List.foldl
                (\m so -> List.foldl (\part ok -> ok |> Result.andThen (\_ -> checkTail ("'" ++ m.name ++ "' in '" ++ f.root ++ "'") True part)) so [ m.prologue, m.body, m.flush ])
                (Ok ())
                f.members

        stateInit =
            c
                (if rootIsGenerator then
                    pass

                 else
                    0
                )
                :: List.concat
                    (List.indexedMap
                        (\mi m ->
                            if mi == 0 && not rootIsGenerator then
                                params ++ List.map (relocate layout 0 m) m.stateInit

                            else
                                List.repeat (m.paramWidth + List.length m.stateInit) (c 0)
                        )
                        f.members
                    )

        -- each member's part of the head, in the order the members are in
        arms part atEnd fresh =
            List.foldl
                (\( mi, m ) so ->
                    so
                        |> Result.andThen
                            (\( done, next ) ->
                                lower layout mi atEnd 0 identity (part m) next |> Result.map (\( stmts, last ) -> ( done ++ [ ( toFloat mi, stmts ) ], last ))
                            )
                )
                (Ok ( [], fresh ))
                (List.indexedMap Tuple.pair f.members)

        prologue fresh =
            if rootIsGenerator then
                Ok ( [ Emit (frame layout (toFloat (Maybe.withDefault 0 (Dict.get f.root layout.genIndex))) params) ], fresh )

            else
                case f.members of
                    first :: _ ->
                        lower layout 0 False 0 identity first.prologue fresh

                    [] ->
                        Err (Broken ("'" ++ f.root ++ "' is a family of nothing"))
    in
    checked
        |> Result.andThen (\_ -> prologue 0)
        |> Result.andThen
            (\( headPrologue, afterPrologue ) ->
                arms .body False afterPrologue
                    |> Result.andThen
                        (\( bodies, afterBodies ) ->
                            arms .flush True afterBodies
                                |> Result.andThen
                                    (\( flushes, _ ) ->
                                        let
                                            head =
                                                { name = f.root ++ "#head"
                                                , paramWidth = f.paramWidth
                                                , inputWidth = f.inputWidth
                                                , outputWidth = layout.frameWidth
                                                , stateInit = stateInit
                                                , prologue = headPrologue
                                                , body = dispatch (State 0) (( pass, [ Emit (frame layout 0 inputs) ] ) :: bodies)
                                                , flush = dispatch (State 0) flushes
                                                , access = Nothing
                                                }

                                            payload =
                                                List.map (\i -> Input (1 + i)) (List.range 0 (f.outputWidth - 1))

                                            generated =
                                                List.foldr
                                                    (\( i, g ) rest ->
                                                        let
                                                            where_ =
                                                                "generator '" ++ g.name ++ "'"
                                                        in
                                                        Result.map2 (\stmts more -> ( toFloat (i + 1), stmts ) :: more)
                                                            (checkTail where_ True g.body |> Result.andThen (\_ -> toFeeds layout where_ g.body))
                                                            rest
                                                    )
                                                    (Ok [])
                                                    (List.indexedMap Tuple.pair f.generators)
                                        in
                                        generated
                                            |> Result.map
                                                (\calls ->
                                                    let
                                                        gen =
                                                            { name = f.root ++ "#gen"
                                                            , paramWidth = 0
                                                            , inputWidth = layout.frameWidth
                                                            , outputWidth = f.outputWidth
                                                            , stateInit = []
                                                            , prologue = []
                                                            , body = dispatch (Input 0) (( 0, [ Emit payload ] ) :: calls)
                                                            , flush = []
                                                            , access = Nothing
                                                            }
                                                    in
                                                    [ KernelProcess head
                                                    , KernelProcess gen
                                                    , PipelineProcess { name = f.root, paramWidth = f.paramWidth, stages = [ Named head.name [ params ], Named gen.name [] ] }
                                                    ]
                                                )
                                    )
                        )
            )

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

An example. This process passes its first token on and from then on is
`Swap`:

    FirstThenSwap : Point >> Point
        ∀ (x, y)
            >> (x, y)
            ⇒ Swap

Its family has two members, itself (member 0) and Swap (member 1), and no
generators. These are the two kernels it becomes, written out as Nile. A
frame is a tag and a Point, and `which` is the head's state, 0 to begin
with:

    FirstThenSwap#head : Point >> Frame
        ∀ (x, y)
            if which = -1       >> (0, x, y)
            else if which = 0   >> (0, x, y)
                                which' = 1
            else if which = 1   >> (0, y, x)

    FirstThenSwap#gen : Frame >> Point
        ∀ (tag, x, y)
            if tag = 0          >> (x, y)

This module reads top down: the two kernels, the layout they share, a
member's statements as the head does them, a generator's as the `gen`
kernel does them.

-}

import Mooi exposing (Error(..))
import Umgeni.Ir as Ir exposing (Call, ForwardStage(..), Kernel, Process(..), ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Results as Results
import Umgeni.Substitute.Lowering as Lowering exposing (Lowering)


type alias Generator =
    { name : String
    , paramWidth : Int
    , body : List Statement -- its parameters are the frame's slots after the tag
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
plainKernel kernel =
    if List.any isForward (Ir.allStatements (kernel.prologue ++ kernel.body ++ kernel.flush)) then
        Err (Broken ("'" ++ kernel.name ++ "': a mid-stream ⇒ in a kernel not compiled as a family"))

    else
        Ok kernel


isForward : Statement -> Bool
isForward statement =
    case statement of
        Forward _ ->
            True

        _ ->
            False



-- THE TWO KERNELS


{-| A family as ordinary processes: the head kernel, the `gen` kernel, and
under the root's own name the pipeline of the two.
-}
assembleFamily : Family -> Result Error (List Process)
assembleFamily family =
    let
        layout =
            layoutOf family
    in
    Result.map2
        (\head generator ->
            [ KernelProcess head
            , KernelProcess generator
            , PipelineProcess
                { name = family.root
                , paramWidth = family.paramWidth
                , stages = [ Named head.name [ slots Param family.paramWidth ], Named generator.name [] ]
                }
            ]
        )
        (headKernel layout)
        (generatorKernel layout)


{-| The head is whichever member the process is now: for each token it does
that member's body, and at the end that member's flush. Once it is the
identity it passes its input on.
-}
headKernel : Layout -> Result Error Kernel
headKernel layout =
    Results.traverse (forwardsComeLast layout.family) layout.family.members
        |> Result.andThen (\_ -> Lowering.run (loweredHead layout))


loweredHead : Layout -> Lowering Kernel
loweredHead layout =
    let
        family =
            layout.family

        passInputOn =
            { tag = passingOn, statements = [ Emit (frame layout outputTag (slots Input family.inputWidth)) ] }
    in
    Lowering.map3
        (\prologue bodies flushes ->
            { name = family.root ++ "#head"
            , paramWidth = family.paramWidth
            , inputWidth = family.inputWidth
            , outputWidth = layout.frameWidth
            , stateInit = headState layout
            , prologue = prologue
            , body = dispatch whichMember (passInputOn :: bodies)
            , flush = dispatch whichMember flushes
            , access = Nothing
            }
        )
        (headPrologue layout)
        (ofEachMember layout .body { atEndOfStream = False })
        (ofEachMember layout .flush { atEndOfStream = True })


forwardsComeLast : Family -> Kernel -> Result Error ()
forwardsComeLast family member =
    Results.traverse (checkTail (inFamily family member) True) [ member.prologue, member.body, member.flush ]
        |> Result.map (always ())


{-| The head starts as the root, the family's parameters being the root's.
A root that is a generator is called by the head's prologue, and the head
starts as the identity.
-}
headState : Layout -> List ScalarExpr
headState layout =
    let
        zeros member =
            List.repeat (slotsOf member.kernel) (Const 0)
    in
    case ( generatorTag layout layout.family.root, layout.members ) of
        ( Nothing, root :: others ) ->
            Const (toFloat root.index)
                :: slots Param layout.family.paramWidth
                ++ List.map (relocate root) root.kernel.stateInit
                ++ List.concatMap zeros others

        _ ->
            Const (toFloat passingOn) :: List.concatMap zeros layout.members


headPrologue : Layout -> Lowering (List Statement)
headPrologue layout =
    case ( generatorTag layout layout.family.root, layout.members ) of
        ( Just tag, _ ) ->
            Lowering.succeed [ Emit (frame layout tag (slots Param layout.family.paramWidth)) ]

        ( Nothing, root :: _ ) ->
            lower (asItself layout { atEndOfStream = False } root) root.kernel.prologue

        ( Nothing, [] ) ->
            Lowering.fail (Broken ("'" ++ layout.family.root ++ "' is a family of nothing"))


{-| Each member's part of the head (its body, or its flush), in the order
the members are in, for the head to choose among.
-}
ofEachMember : Layout -> (Kernel -> List Statement) -> { atEndOfStream : Bool } -> Lowering (List Arm)
ofEachMember layout part when =
    Lowering.traverse
        (\member -> lower (asItself layout when member) (part member.kernel) |> Lowering.map (Arm member.index))
        layout.members


{-| The `gen` kernel takes frames. One tagged as an output token it emits,
without the tag. One that calls a generator it answers with that
generator's body.
-}
generatorKernel : Layout -> Result Error Kernel
generatorKernel layout =
    let
        emitPayload =
            { tag = outputTag, statements = [ Emit (slots (\index -> Input (1 + index)) layout.family.outputWidth) ] }
    in
    Results.traverse (generatorBody layout) layout.generators
        |> Result.map
            (\bodies ->
                { name = layout.family.root ++ "#gen"
                , paramWidth = 0
                , inputWidth = layout.frameWidth
                , outputWidth = layout.family.outputWidth
                , stateInit = []
                , prologue = []
                , body = dispatch (Input 0) (emitPayload :: bodies)
                , flush = []
                , access = Nothing
                }
            )


generatorBody : Layout -> Tagged -> Result Error Arm
generatorBody layout { tag, generator } =
    let
        where_ =
            "generator '" ++ generator.name ++ "'"
    in
    checkTail where_ True generator.body
        |> Result.andThen (\_ -> toFeeds layout where_ generator.body)
        |> Result.map (Arm tag)


{-| What is done for one value of a tag.
-}
type alias Arm =
    { tag : Int
    , statements : List Statement
    }


{-| if (tag = k0) … else if (tag = k1) …: one dispatch a token.
-}
dispatch : ScalarExpr -> List Arm -> List Statement
dispatch tag arms =
    List.foldr (\arm rest -> [ If (Bin "eq" tag (Const (toFloat arm.tag))) arm.statements rest ]) [] arms


{-| `⇒` ends the process, so nothing may follow it: it must be the last
statement of its block, in a block that is itself last, and so on outward.
`tail` says whether the block these statements are is such a one.
-}
checkTail : String -> Bool -> List Statement -> Result Error ()
checkTail where_ tail statements =
    case statements of
        [] ->
            Ok ()

        statement :: rest ->
            checkLast where_ (tail && List.isEmpty rest) statement
                |> Result.andThen (\_ -> checkTail where_ tail rest)


{-| One statement, with whether it is the last thing its process does:
only then may it be a `⇒`.
-}
checkLast : String -> Bool -> Statement -> Result Error ()
checkLast where_ last statement =
    case statement of
        Forward _ ->
            if last then
                Ok ()

            else
                Err (Refused (where_ ++ ": statements follow a mid-stream ⇒"))

        If _ then_ else_ ->
            checkTail where_ last then_
                |> Result.andThen (\_ -> checkTail where_ last else_)

        _ ->
            Ok ()


inFamily : Family -> Kernel -> String
inFamily family member =
    "'" ++ member.name ++ "' in '" ++ family.root ++ "'"


{-| So many slots of one kind, from the first.
-}
slots : (Int -> ScalarExpr) -> Int -> List ScalarExpr
slots kind width =
    List.map kind (List.range 0 (width - 1))



-- THE LAYOUT


{-| How a family lies in the head kernel's state and in the frames the head
emits.

The state: slot 0 says which member the process is now, by its index, or
that it has become the identity. After it come the members, each with its
parameters and then its own state.

A frame: slot 0 is a tag, 0 for an output token or a generator's own tag
for a call of it, and after it the token or the call's arguments. Every
frame is as wide as the widest.

-}
type alias Layout =
    { family : Family
    , members : List Member
    , generators : List Tagged
    , frameWidth : Int
    }


type alias Member =
    { index : Int
    , kernel : Kernel
    , base : Int -- where its parameters start in the head's state
    }


type alias Tagged =
    { tag : Int
    , generator : Generator
    }


layoutOf : Family -> Layout
layoutOf family =
    let
        member index kernel =
            { index = index
            , kernel = kernel
            , base = 1 + List.sum (List.map slotsOf (List.take index family.members))
            }

        tagged index generator =
            { tag = outputTag + 1 + index, generator = generator }
    in
    { family = family
    , members = List.indexedMap member family.members
    , generators = List.indexedMap tagged family.generators
    , frameWidth = 1 + List.foldl max family.outputWidth (List.map .paramWidth family.generators)
    }


{-| How much of the head's state a member takes.
-}
slotsOf : Kernel -> Int
slotsOf kernel =
    kernel.paramWidth + List.length kernel.stateInit


whichMember : ScalarExpr
whichMember =
    State 0


setWhichMember : Int -> Statement
setWhichMember index =
    SetState 0 (Const (toFloat index))


{-| What `whichMember` is when the process has become the identity and
passes its input on: no member's index.
-}
passingOn : Int
passingOn =
    -1


outputTag : Int
outputTag =
    0


memberNamed : Layout -> String -> Maybe Member
memberNamed layout name =
    List.head (List.filter (\member -> member.kernel.name == name) layout.members)


generatorTag : Layout -> String -> Maybe Int
generatorTag layout name =
    List.head (List.filter (\tagged -> tagged.generator.name == name) layout.generators)
        |> Maybe.map .tag


{-| A member's own state, as slots of the head's.
-}
ownState : Member -> Int -> Int
ownState member index =
    member.base + member.kernel.paramWidth + index


{-| A member's parameters and state as slots of the head's state.
-}
relocate : Member -> ScalarExpr -> ScalarExpr
relocate member =
    Ir.mapLeaves
        (\leaf ->
            case leaf of
                Param index ->
                    State (member.base + index)

                State index ->
                    State (ownState member index)

                _ ->
                    leaf
        )


{-| A frame: its tag, the values, padded with zeros to the frame's width.
-}
frame : Layout -> Int -> List ScalarExpr -> List ScalarExpr
frame layout tag values =
    Const (toFloat tag) :: values ++ List.repeat (layout.frameWidth - 1 - List.length values) (Const 0)


{-| A generator's call as a frame; only a generator may be called this way.
-}
callFrame : Layout -> String -> Call -> Result Error (List ScalarExpr)
callFrame layout where_ call =
    case generatorTag layout call.name of
        Just tag ->
            Ok (frame layout tag call.args)

        Nothing ->
            Err
                (Refused
                    (where_
                        ++ ": '"
                        ++ call.name
                        ++ "' is not a generator, so only the first stage of a mid-stream ⇒ may name it"
                    )
                )



-- A MEMBER'S STATEMENTS, AS THE HEAD DOES THEM


{-| Where lowering stands: in which member's statements, and whether they
run at the end of the stream (a member become then is flushed at once).
A member's statements written in where another becomes it are so many
becomings deep, and their locals are renamed so that they cannot shadow
the code they are written into.
-}
type alias Place =
    { layout : Layout
    , member : Member
    , atEndOfStream : Bool
    , depth : Int
    , rename : String -> String
    }


{-| A member's statements where the head does them as that member.
-}
asItself : Layout -> { atEndOfStream : Bool } -> Member -> Place
asItself layout when member =
    { layout = layout
    , member = member
    , atEndOfStream = when.atEndOfStream
    , depth = 0
    , rename = identity
    }


{-| Substitution chains (a member becoming a member becoming…) are inlined,
so they end somewhere: this deep.
-}
maxDepth : Int
maxDepth =
    8


{-| A member's statements rewritten into the head's space: its slots
relocated, its emits as frames, each ⇒ as the generator frames it emits and
what it becomes.
-}
lower : Place -> List Statement -> Lowering (List Statement)
lower place statements =
    Lowering.traverse (lowerStatement place) statements |> Lowering.map List.concat


lowerStatement : Place -> Statement -> Lowering (List Statement)
lowerStatement place statement =
    let
        expr =
            lowerExpr place
    in
    case statement of
        Let name value ->
            Lowering.succeed [ Let (place.rename name) (expr value) ]

        Assign name value ->
            Lowering.succeed [ Assign (place.rename name) (expr value) ]

        SetState index value ->
            Lowering.succeed [ SetState (ownState place.member index) (expr value) ]

        Emit values ->
            Lowering.succeed [ Emit (frame place.layout outputTag (List.map expr values)) ]

        Feed values ->
            Lowering.succeed [ Feed (List.map expr values) ]

        TailFeed values ->
            Lowering.succeed [ TailFeed (List.map expr values) ]

        If condition then_ else_ ->
            Lowering.map2 (\thens elses -> [ If (expr condition) thens elses ]) (lower place then_) (lower place else_)

        Forward stages ->
            forward place (List.map (Ir.mapArguments expr) stages)


lowerExpr : Place -> ScalarExpr -> ScalarExpr
lowerExpr place expr =
    relocate place.member expr
        |> Ir.mapLeaves
            (\leaf ->
                case leaf of
                    Local name ->
                        Local (place.rename name)

                    _ ->
                        leaf
            )


{-| `⇒ S1 → G2 → … → Gn`: the downstream generators' frames first, the last
stage first (the worklist runs them in order); then the head becomes S1.
-}
forward : Place -> List ForwardStage -> Lowering (List Statement)
forward place stages =
    if place.depth > maxDepth then
        Lowering.fail (Refused (whereIs place ++ ": substitution chain too deep"))

    else
        case stages of
            [] ->
                Lowering.fail (Broken (whereIs place ++ ": a mid-stream ⇒ names nothing"))

            first :: downstream ->
                Lowering.map2 (++)
                    (Lowering.fromResult (callsOf place (List.reverse downstream)))
                    (turnInto place first)


callsOf : Place -> List ForwardStage -> Result Error (List Statement)
callsOf place stages =
    Results.traverse (callFrame place.layout (whereIs place)) (Ir.calls stages)
        |> Result.map (List.map Emit)


{-| What the head is from here on: the first stage of a ⇒. It becomes a
member; or it passes its input on, when the stage is `(→)`, or is a
generator, which is called first.
-}
turnInto : Place -> ForwardStage -> Lowering (List Statement)
turnInto place stage =
    case stage of
        PassOn ->
            Lowering.succeed [ setWhichMember passingOn ]

        Invoke call ->
            case ( generatorTag place.layout call.name, memberNamed place.layout call.name ) of
                ( Just tag, _ ) ->
                    Lowering.succeed [ Emit (frame place.layout tag call.args), setWhichMember passingOn ]

                ( Nothing, Just member ) ->
                    become place member call.args

                ( Nothing, Nothing ) ->
                    Lowering.fail (Refused (whereIs place ++ ": unknown substitution target '" ++ call.name ++ "'"))


whereIs : Place -> String
whereIs place =
    inFamily place.layout.family place.member.kernel


{-| Become a member: bind its parameters, give its state its first values,
run its prologue; at the end of the stream it is flushed at once too.
-}
become : Place -> Member -> List ScalarExpr -> Lowering (List Statement)
become from member args =
    Lowering.nextNumber |> Lowering.andThen (becomeNumbered from member args)


becomeNumbered : Place -> Member -> List ScalarExpr -> Int -> Lowering (List Statement)
becomeNumbered from member args number =
    let
        writtenIn =
            { from | member = member, depth = from.depth + 1, rename = \name -> name ++ "#i" ++ String.fromInt number }

        firstState index value =
            SetState (ownState member index) (relocate member value)
    in
    Lowering.map2
        (\prologue flush ->
            bindParams number member args
                ++ List.indexedMap firstState member.kernel.stateInit
                ++ [ scoped prologue, setWhichMember member.index ]
                ++ flush
        )
        (lower writtenIn member.kernel.prologue)
        (flushedAtOnce writtenIn)


{-| A member's parameters set from the arguments, by way of temporaries:
the arguments may read the very slots being overwritten.
-}
bindParams : Int -> Member -> List ScalarExpr -> List Statement
bindParams number member args =
    let
        temporary index =
            "b#" ++ String.fromInt number ++ "#" ++ String.fromInt index
    in
    List.indexedMap (\index arg -> Let (temporary index) arg) args
        ++ List.indexedMap (\index _ -> SetState (member.base + index) (Local (temporary index))) args


flushedAtOnce : Place -> Lowering (List Statement)
flushedAtOnce place =
    if place.atEndOfStream then
        lower place place.member.kernel.flush |> Lowering.map (\flush -> [ scoped flush ])

    else
        Lowering.succeed []


{-| Statements with a scope of their own for the locals they declare.
-}
scoped : List Statement -> Statement
scoped statements =
    If (Const 1) statements []



-- A GENERATOR'S STATEMENTS, AS THE GEN KERNEL DOES THEM


{-| A generator's ⇒ feeds its stages back first to last, so the worklist
runs them last to first.
-}
toFeeds : Layout -> String -> List Statement -> Result Error (List Statement)
toFeeds layout where_ statements =
    Results.traverse (feedsOf layout where_) statements |> Result.map List.concat


feedsOf : Layout -> String -> Statement -> Result Error (List Statement)
feedsOf layout where_ statement =
    case statement of
        Forward stages ->
            Results.traverse (callFrame layout where_) (Ir.calls stages) |> Result.map (List.map Feed)

        If condition then_ else_ ->
            Result.map2 (\thens elses -> [ If condition thens elses ])
                (toFeeds layout where_ then_)
                (toFeeds layout where_ else_)

        _ ->
            Ok [ statement ]

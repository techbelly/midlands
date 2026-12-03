module Umgeni.Gpu.Stage exposing (Settings, Stages, stages)

{-| The kernels of one pass, as WGSL functions.

They are fused as the JavaScript back end fuses them. Stage j is a function
of its token's numbers, `stj(a0, a1, …)`, and where the Nile says `>>` it
calls `st(j+1)` with the numbers; the last stage's `>>` is the sink's.

Every thread runs the whole chain by itself, so what a kernel keeps is the
thread's own: its state `Sj`, and, if it feeds itself (`<<`), a list `Fj` of
the tokens waiting, with `spj` the number of them. WGSL has no recursion
and no growing arrays, so the list has a fixed size and the kernel's body
runs in a loop until the list is empty. A list that is full sets the
`OVERFLOW` word and drops the token; a loop that will not end is stopped
after a million turns. Neither can hang the GPU.

Not every kernel can run this way, and `admit` says which cannot and why.

-}

import Umgeni.Gpu.Sink exposing (Sink)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (Access(..), FusedStage, Kernel, ScalarExpr(..), Stmt(..))
import Umgeni.Pass.Tail as Tail exposing (Looping(..))


type alias Settings =
    { pipeline : String -- its name, for a refusal to say
    , cap : Int -- how many waiting tokens a thread's list holds
    , sink : Sink -- where the last stage's `>>` goes
    }


{-| A pass's stages, as the pieces of a shader.
-}
type alias Stages =
    { declarations : List String -- at the top: each stage's state, and its list if it has one
    , functions : List String -- the stages and then the flushes, each after what it calls
    , atStart : List String -- for a thread's start: state set, lists emptied
    , atEnd : List String -- for a segment's end: the flushes, in order
    , overflows : Bool -- some stage has a list, which can be full
    }


{-| The stages of a pass whose tokens are `width` numbers wide. In a pass
over a grid's segments `majorKey` is the slot the grid's major key comes
in by; it is followed from stage to stage, since a kernel that keeps state
must keep it by that key.
-}
stages : Settings -> Int -> Maybe Int -> List FusedStage -> Result String Stages
stages settings width majorKey list =
    if List.isEmpty list then
        -- nothing stands between the tokens and the sink
        let
            arguments =
                List.map (\i -> "a" ++ String.fromInt i) (List.range 0 (width - 1))
        in
        Ok
            { declarations = []
            , functions = [ "fn st0(" ++ floats arguments ++ ") {\n" ++ settings.sink.emit "  " arguments ++ "\n}" ]
            , atStart = []
            , atEnd = []
            , overflows = False
            }

    else
        let
            last =
                List.length list - 1
        in
        List.foldl
            (\( j, st ) so ->
                so
                    |> Result.andThen
                        (\( key, made ) ->
                            admit settings.pipeline key st.kernel
                                |> Result.andThen
                                    (\keyAfter ->
                                        stage settings j (j < last) st
                                            |> Result.map (\one -> ( keyAfter, made ++ [ one ] ))
                                    )
                        )
            )
            (Ok ( majorKey, [] ))
            (List.indexedMap Tuple.pair list)
            |> Result.map (\( _, made ) -> together made)


{-| WGSL wants a function written before any that calls it. A stage calls
the next, so the stages go last first; a flush calls the stage after its
own, so the flushes go after them all.
-}
together : List Stage -> Stages
together made =
    { declarations = List.concatMap .declarations made
    , functions = List.reverse (List.map .function made) ++ List.filterMap (\one -> Maybe.map Tuple.second one.flush) made
    , atStart = List.concatMap .atStart made
    , atEnd = List.filterMap (\one -> Maybe.map (\( call, _ ) -> "  " ++ call) one.flush) made
    , overflows = List.any .overflows made
    }



-- WHICH KERNELS CAN RUN A THREAD TO A TOKEN, OR TO A SEGMENT


{-| What a kernel must be to run this way, or the refusal that names what
it is not.

A prologue runs once for a stream, and here there is no once. A flush runs
at the end of a stream, and so needs a segment to be the end of. A kernel
that carries state from token to token needs the tokens in order, which
only a segment gives; and then it must have declared a scan or a window by
the grid's major key, which is what says the segments do not need one
another.

`key` is the slot the major key comes into this kernel by (none, in a pass
over tokens); the answer is the slot it leaves by, for the next stage.

-}
admit : String -> Maybe Int -> Kernel -> Result String (Maybe Int)
admit pipeline key k =
    let
        refuse why =
            Err ("'" ++ k.name ++ "' in '" ++ pipeline ++ "': " ++ why)

        keepsState =
            List.any isSetState (Ir.allStmts (k.body ++ k.flush))
    in
    if not (List.isEmpty k.prologue) then
        refuse "a prologue runs once per stream, which has no parallel lowering"

    else
        case key of
            Nothing ->
                if not (List.isEmpty k.flush) then
                    refuse "a flush body runs once per stream; it needs a segment (GroupBy → ReduceBy before it)"

                else if keepsState then
                    refuse "carries state across tokens; it needs a declared scan or window over a grouped stream (GroupBy → ReduceBy before it)"

                else
                    Ok Nothing

            Just major ->
                if not keepsState then
                    Ok (carried k major)

                else
                    case k.access of
                        Nothing ->
                            refuse "carries state across tokens without declaring a scan or window by the grid's major key"

                        Just (Scan scan) ->
                            if scan.key /= major then
                                refuse "scans by a field that is not the grid's major key"

                            else
                                Ok (carried k major)

                        Just (Window Nothing) ->
                            refuse "the window must declare its segment ('∷ … by @key') to run one segment per thread"

                        Just (Window (Just by)) ->
                            if by /= major then
                                refuse "windows by a field that is not the grid's major key carried through the stages before it"

                            else
                                Ok (carried k major)


isSetState : Stmt -> Bool
isSetState st =
    case st of
        SetState _ _ ->
            True

        _ ->
            False


{-| The output slot that is the input slot `key`, untouched, in every `>>`
of the body: where the key is to be found by the next stage. None, if no
slot is.
-}
carried : Kernel -> Int -> Maybe Int
carried k key =
    let
        emits =
            List.filterMap
                (\st ->
                    case st of
                        Emit values ->
                            Just values

                        _ ->
                            Nothing
                )
                (Ir.allStmts k.body)

        isKey slot values =
            List.head (List.drop slot values) == Just (Input key)
    in
    if List.isEmpty emits then
        Nothing

    else
        List.filter (\slot -> List.all (isKey slot) emits) (List.range 0 (k.outputWidth - 1))
            |> List.head



-- ONE STAGE


type alias Stage =
    { declarations : List String
    , atStart : List String
    , function : String
    , flush : Maybe ( String, String ) -- the call of its flush, and the flush's function
    , overflows : Bool
    }


stage : Settings -> Int -> Bool -> FusedStage -> Result String Stage
stage settings j hasNext st =
    let
        k =
            st.kernel

        n =
            String.fromInt j

        shape =
            Tail.looping k.body

        waits =
            shape == Worklist
    in
    Result.map2
        (\arguments flushable ->
            let
                env =
                    slots settings st j shape hasNext arguments
            in
            { declarations =
                ("var<private> S" ++ n ++ " : array<f32, " ++ String.fromInt (max 1 (List.length k.stateInit)) ++ ">;")
                    :: when waits
                        [ "var<private> F" ++ n ++ " : array<f32, " ++ String.fromInt (settings.cap * k.inputWidth) ++ ">;"
                        , "var<private> sp" ++ n ++ " : u32;"
                        ]
            , atStart =
                List.indexedMap (\i e -> "  S" ++ n ++ "[" ++ String.fromInt i ++ "] = " ++ Wgsl.expression env e ++ ";") k.stateInit
                    ++ when waits [ "  sp" ++ n ++ " = 0u;" ]
            , function = function settings j shape env k
            , flush =
                if flushable then
                    Just ( "fl" ++ n ++ "();", "fn fl" ++ n ++ "() {\n" ++ Wgsl.statements env "  " k.flush ++ "\n}" )

                else
                    Nothing
            , overflows = waits
            }
        )
        (parameters st)
        (flushes k)


{-| What the pipeline gives the stage for its parameters, each as WGSL
over the pipeline's own (`P`). They are worked out before any token, so
they may read nothing else.
-}
parameters : FusedStage -> Result String (List String)
parameters st =
    List.foldr
        (\e rest ->
            Result.map2 (::)
                (Wgsl.overParams (\i -> "P[" ++ String.fromInt i ++ "u]") e |> Result.mapError noMeaning)
                rest
        )
        (Ok [])
        (List.concat st.args)


{-| Whether the kernel has a flush; one that reads the token is refused,
since at the end of a segment there is none.
-}
flushes : Kernel -> Result String Bool
flushes k =
    let
        readsToken =
            List.concatMap Ir.stmtExprs (Ir.allStmts k.flush)
                |> List.concatMap Ir.allNodes
                |> List.any
                    (\node ->
                        case node of
                            Input _ ->
                                True

                            _ ->
                                False
                    )
    in
    if readsToken then
        Err (noMeaning "input in a flush body")

    else
        Ok (not (List.isEmpty k.flush))


noMeaning : String -> String
noMeaning what =
    what ++ " has no meaning here"


{-| How stage j's slots are spelled, and what its `>>` and `<<` come to. A
stage that feeds reads its token from `Tj`, which a tail feed overwrites;
one that does not reads its arguments. `>>` calls the next stage, or is
the sink's from the last.
-}
slots : Settings -> FusedStage -> Int -> Looping -> Bool -> List String -> Wgsl.Env
slots settings st j shape hasNext arguments =
    let
        n =
            String.fromInt j
    in
    { param = Wgsl.nth arguments
    , state = \i -> "S" ++ n ++ "[" ++ String.fromInt i ++ "]"
    , input =
        \i ->
            if shape == Straight then
                "a" ++ String.fromInt i

            else
                "T" ++ n ++ "[" ++ String.fromInt i ++ "u]"
    , local = Wgsl.local
    , emit =
        \indent values ->
            if hasNext then
                indent ++ "st" ++ String.fromInt (j + 1) ++ "(" ++ String.join ", " values ++ ");"

            else
                settings.sink.emit indent values
    , feed = wait n st.kernel.inputWidth settings.cap
    , tailFeed = goRound n
    }


{-| The stage's function, in its shape (Umgeni.Pass.Tail says what the
shapes are).
-}
function : Settings -> Int -> Looping -> Wgsl.Env -> Kernel -> String
function settings j shape env k =
    let
        n =
            String.fromInt j

        arguments =
            List.map (\i -> "a" ++ String.fromInt i) (List.range 0 (k.inputWidth - 1))

        width =
            String.fromInt k.inputWidth

        token =
            "  var T" ++ n ++ " : array<f32, " ++ width ++ ">;"

        body indent =
            Wgsl.statements env indent k.body
    in
    case shape of
        Straight ->
            "fn st" ++ n ++ "(" ++ floats arguments ++ ") {\n" ++ body "  " ++ "\n}"

        Loop ->
            -- the token into T, then the body: round again on a tail feed, and otherwise done
            looping n
                arguments
                { before = token :: List.indexedMap (\i a -> "  T" ++ n ++ "[" ++ String.fromInt i ++ "] = " ++ a ++ ";") arguments
                , eachTurn = []
                , body = body "    "
                , after = [ "    break;" ]
                }

        Worklist ->
            -- the token onto the list; each turn takes the next off into T,
            -- unless the turn before ended in a tail feed, which left it there
            looping n
                arguments
                { before = [ wait n k.inputWidth settings.cap "  " arguments, token ]
                , eachTurn =
                    [ "    if (!again) {"
                    , "      if (sp" ++ n ++ " == 0u) { break; }"
                    , "      sp" ++ n ++ " -= 1u;"
                    , "      for (var k = 0u; k < " ++ width ++ "u; k += 1u) { T" ++ n ++ "[k] = F" ++ n ++ "[sp" ++ n ++ " * " ++ width ++ "u + k]; }"
                    , "    }"
                    , "    again = false;"
                    ]
                , body = body "    "
                , after = []
                }


{-| A stage whose body runs in a loop. The loop counts its turns and gives
up past a million: a kernel that feeds without end must not hang the GPU.
-}
looping : String -> List String -> { before : List String, eachTurn : List String, body : String, after : List String } -> String
looping n arguments parts =
    String.join "\n"
        (List.concat
            [ [ "fn st" ++ n ++ "(" ++ floats arguments ++ ") {" ]
            , parts.before
            , [ "  var again = false;"
              , "  var guard = 0u;"
              , "  loop {"
              , "    if (guard > 1000000u) { break; }"
              , "    guard += 1u;"
              ]
            , parts.eachTurn
            , [ parts.body ]
            , parts.after
            , [ "  }"
              , "}"
              ]
            ]
        )


{-| `<<`: the token onto stage n's list of `cap` tokens, each `width` wide.
A full list sets OVERFLOW and the token is lost.
-}
wait : String -> Int -> Int -> String -> List String -> String
wait n width cap indent values =
    String.join "\n"
        (List.concat
            [ [ indent ++ "if (sp" ++ n ++ " < " ++ String.fromInt cap ++ "u) {" ]
            , List.indexedMap (\i v -> indent ++ "  F" ++ n ++ "[sp" ++ n ++ " * " ++ String.fromInt width ++ "u + " ++ String.fromInt i ++ "u] = " ++ v ++ ";") values
            , [ indent ++ "  sp" ++ n ++ " += 1u;"
              , indent ++ "} else {"
              , indent ++ "  atomicStore(&OVERFLOW, 1u);"
              , indent ++ "}"
              ]
            ]
        )


{-| A tail feed: the new token is the next turn's. Its values are worked
out first, since they read the old token, and then put in T. `again` tells
a loop with a list not to take a token off it this turn.

The values wait in `next0`, `next1`, … and not `f0`, `f1`, …: `f16` and
`f32` are WGSL's own words, and a token can have that many fields.

-}
goRound : String -> String -> List String -> String
goRound n indent values =
    String.join "\n"
        (List.concat
            [ [ indent ++ "{" ]
            , List.indexedMap (\i v -> indent ++ "  let next" ++ String.fromInt i ++ " = " ++ v ++ ";") values
            , List.indexedMap (\i _ -> indent ++ "  T" ++ n ++ "[" ++ String.fromInt i ++ "] = next" ++ String.fromInt i ++ ";") values
            , [ indent ++ "  again = true;"
              , indent ++ "  continue;"
              , indent ++ "}"
              ]
            ]
        )



-- HELPERS


{-| Names as a function's parameters, each a float.
-}
floats : List String -> String
floats names =
    String.join ", " (List.map (\name -> name ++ " : f32") names)


when : Bool -> List a -> List a
when condition items =
    if condition then
        items

    else
        []

module Umgeni.Gpu.Texture exposing (texture)

{-| A texture for the GPU: a process from a point to a colour, as one WGSL
function, `paint(px, py) -> vec4f` (alpha, red, green, blue).

A gradient, a flat colour, a compositor of two textures: each is made of
kernels that give exactly one token for each token they take and keep
nothing between tokens. Such a kernel is a function of its token, and a
pipeline of them is the functions one after another. So the kernels'
bodies are written out in a row inside `paint`. Each kernel's `>>`
becomes `let`s, and the next kernel reads those as its token. A kernel's
state is worked out from its parameters and never written again, so it
too is `let`s.

Every kernel in the row gets a number, and its names carry it (`s3_out0`,
`s3_vx`), so that two kernels that both call something `x` do not meet.

Filters are not like this (a blur takes several samples for a point and
adds them up with a kernel that keeps state), and neither is anything
that needs the whole stream. Those are refused with the reason, and a host
paints them on the CPU.

-}

import Dict exposing (Dict)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (FusedStage, Kernel, Module, Process(..), Run(..), ScalarExpr, Stage(..), Statement(..))
import Umgeni.Lists exposing (lines)
import Umgeni.Results as Results


{-| The WGSL of the process of that name as a texture, or why it is not
one.
-}
texture : Module -> String -> Result String String
texture library name =
    let
        processes =
            Dict.fromList (List.map (\one -> ( Ir.processName one, one )) library.processes)
    in
    case Dict.get name processes of
        Nothing ->
            Err ("'" ++ name ++ "' did not compile")

        Just root ->
            if paramWidth root > 0 then
                -- a texture is called with a point and nothing else
                Err ("'" ++ name ++ "' takes parameters, and a texture is given none: name a pipeline that gives it them")

            else
                process processes root [] { lines = [], kernels = 0, values = [ "px", "py" ] }
                    |> Result.andThen (paint name)


{-| The painting as the function `paint`, if what it leaves is a colour.
-}
paint : String -> Painting -> Result String String
paint name painting =
    if List.length painting.values /= 4 then
        Err ("'" ++ name ++ "' produces " ++ String.fromInt (List.length painting.values) ++ " values per point, not a Color")

    else
        Ok
            (lines
                (List.concat
                    [ [ "// generated from Nile texture " ++ name ++ ": returns (a, r, g, b), premultiplied"
                      , "fn paint(px : f32, py : f32) -> vec4f {"
                      ]
                    , painting.lines
                    , [ "  return vec4f(" ++ String.join ", " painting.values ++ ");"
                      , "}"
                      ]
                    ]
                )
            )


paramWidth : Process -> Int
paramWidth p =
    case p of
        KernelProcess k ->
            k.paramWidth

        PipelineProcess pipeline ->
            pipeline.paramWidth

        FusedProcess fused ->
            fused.paramWidth



-- THE ROW OF KERNELS


{-| The body of `paint` so far, how many kernels are in it, and the names
of the values the last of them left: the next one's token.
-}
type alias Painting =
    { lines : List String
    , kernels : Int
    , values : List String
    }


{-| Something that adds to the painting: it reads the values there as its
token, writes its lines, and leaves the names of its own values.
-}
type alias Step =
    Painting -> Result String Painting


process : Dict String Process -> Process -> List String -> Step
process processes p params =
    case p of
        KernelProcess k ->
            kernel k params

        PipelineProcess pipeline ->
            stages processes params pipeline.stages

        FusedProcess fused ->
            inTurn (List.map (run processes params) fused.runs)


run : Dict String Process -> List String -> Run -> Step
run processes params r =
    case r of
        Kernels list ->
            inTurn (List.map (fusedStage params) list)

        Whole s ->
            stage processes params s


fusedStage : List String -> FusedStage -> Step
fusedStage params fused painting =
    arguments params fused.args
        |> Result.andThen (\given -> kernel fused.kernel given painting)


stages : Dict String Process -> List String -> List Stage -> Step
stages processes params list =
    inTurn (List.map (stage processes params) list)


stage : Dict String Process -> List String -> Stage -> Step
stage processes params s painting =
    let
        wholeStream kind =
            Err ("'" ++ kind ++ "' is a whole-stream stage")
    in
    case s of
        Identity ->
            Ok painting

        Named name args ->
            case Dict.get name processes of
                Nothing ->
                    Err ("'" ++ name ++ "' did not compile")

                Just target ->
                    arguments params args
                        |> Result.andThen (\given -> process processes target given painting)

        DupZip first second ->
            sideBySide (stages processes params first) (stages processes params second) painting

        SortBy _ ->
            wholeStream "sortBy"

        Reverse ->
            wholeStream "reverse"

        DupCat _ _ ->
            wholeStream "dupCat"

        GroupBy _ _ ->
            wholeStream "groupBy"

        ReduceBy _ _ _ ->
            wholeStream "reduceBy"


{-| Two steps of the same point: both are worked out from the token as it
stands, and what they leave is paired.
-}
sideBySide : Step -> Step -> Step
sideBySide first second painting =
    first painting
        |> Result.andThen
            (\left ->
                second { left | values = painting.values }
                    |> Result.map (\right -> { right | values = left.values ++ right.values })
            )


{-| One kernel's body, added to the painting. Its parameters and its token
are names already in `paint`; what it emits gets names of its own.
-}
kernel : Kernel -> List String -> Step
kernel k params painting =
    if not (isMap k) then
        Err ("'" ++ k.name ++ "' is not a map kernel (one output per input, no carried state)")

    else if List.length painting.values /= k.inputWidth then
        Err ("'" ++ k.name ++ "' expects " ++ String.fromInt k.inputWidth ++ " inputs, given " ++ String.fromInt (List.length painting.values))

    else
        let
            own name =
                "s" ++ String.fromInt painting.kernels ++ "_" ++ name

            numbered name i =
                own (name ++ String.fromInt i)

            out indent i value =
                indent ++ "let " ++ numbered "out" i ++ " = " ++ value ++ ";"

            slots =
                { param = Wgsl.nth params
                , state = numbered "state"
                , input = Wgsl.nth painting.values
                , local = \name -> own (Wgsl.local name)
                , emit = \indent values -> String.join "\n" (List.indexedMap (out indent) values)
                , feed = \_ _ -> ""
                , tailFeed = \_ _ -> ""
                }
        in
        Ok
            { kernels = painting.kernels + 1
            , lines =
                List.concat
                    [ painting.lines
                    , List.indexedMap (\i initial -> "  let " ++ slots.state i ++ " = " ++ Wgsl.expression slots initial ++ ";") k.stateInit
                    , [ "  // " ++ k.name
                      , Wgsl.statements slots "  " k.body
                      ]
                    ]
            , values = List.map (numbered "out") (List.range 0 (k.outputWidth - 1))
            }


{-| A kernel that gives one token for each it takes, by itself: nothing
before the first token or after the last, nothing fed back, nothing kept,
and exactly one `>>`, which is the last thing it does.
-}
isMap : Kernel -> Bool
isMap k =
    let
        isEmit statement =
            case statement of
                Emit _ ->
                    True

                _ ->
                    False

        keepsOrFeeds statement =
            case statement of
                Feed _ ->
                    True

                TailFeed _ ->
                    True

                Assign _ _ ->
                    True

                SetState _ _ ->
                    True

                _ ->
                    False
    in
    case List.reverse k.body of
        last :: before ->
            List.isEmpty k.prologue
                && List.isEmpty k.flush
                && isEmit last
                && not (List.any (\statement -> isEmit statement || keepsOrFeeds statement) (Ir.allStatements before))

        [] ->
            False


{-| What a pipeline gives a stage for its parameters, as WGSL over the
pipeline's own, which are names in `paint` (or numbers, for a paint with
its colours written in).
-}
arguments : List String -> List (List ScalarExpr) -> Result String (List String)
arguments params args =
    let
        overPipelines argument =
            Wgsl.overParams (Wgsl.nth params) argument
                |> Result.mapError (\kind -> "pipeline " ++ kind)
    in
    Results.traverse overPipelines (List.concat args)


{-| Steps one after another, each taking what the one before left.
-}
inTurn : List Step -> Step
inTurn steps painting =
    Results.fold (\step soFar -> step soFar) painting steps

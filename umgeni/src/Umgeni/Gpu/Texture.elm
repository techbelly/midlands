module Umgeni.Gpu.Texture exposing (texture)

import Dict exposing (Dict)
import Umgeni.CLike.Statements exposing (Slots)
import Umgeni.Gpu.Wgsl as Wgsl
import Umgeni.Ir as Ir exposing (FusedStage, Kernel, Module, Process(..), Run(..), ScalarExpr, Stage(..), Statement(..))
import Umgeni.Lists exposing (lines)
import Umgeni.Results as Results


{-| The process of that name as the WGSL function `paint(px, py) -> vec4f`, or why it is not a texture.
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
                Err ("'" ++ name ++ "' takes parameters, and a texture is given none: name a pipeline that gives it them")

            else
                process processes root [] { lines = [], kernels = 0, values = [ "px", "py" ] }
                    |> Result.andThen (paint name)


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
paramWidth aProcess =
    case aProcess of
        KernelProcess aKernel ->
            aKernel.paramWidth

        PipelineProcess pipeline ->
            pipeline.paramWidth

        FusedProcess fused ->
            fused.paramWidth


{-| The body of `paint` so far, how many kernels are in it, and the names of the values the last left.
-}
type alias Painting =
    { lines : List String
    , kernels : Int
    , values : List String
    }


{-| Adds to the painting: reads the values there as its token, and leaves the names of its own.
-}
type alias Step =
    Painting -> Result String Painting


process : Dict String Process -> Process -> List String -> Step
process processes aProcess params =
    case aProcess of
        KernelProcess aKernel ->
            kernel aKernel params

        PipelineProcess pipeline ->
            stages processes params pipeline.stages

        FusedProcess fused ->
            inTurn (List.map (run processes params) fused.runs)


run : Dict String Process -> List String -> Run -> Step
run processes params aRun =
    case aRun of
        Kernels list ->
            inTurn (List.map (fusedStage params) list)

        Whole aStage ->
            stage processes params aStage


fusedStage : List String -> FusedStage -> Step
fusedStage params fused painting =
    arguments params fused.args
        |> Result.andThen (\given -> kernel fused.kernel given painting)


stages : Dict String Process -> List String -> List Stage -> Step
stages processes params list =
    inTurn (List.map (stage processes params) list)


stage : Dict String Process -> List String -> Stage -> Step
stage processes params aStage painting =
    let
        wholeStream kind =
            Err ("'" ++ kind ++ "' is a whole-stream stage")
    in
    case aStage of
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


{-| Two steps of the same point: both read the token as it stands, and what they leave is paired.
-}
sideBySide : Step -> Step -> Step
sideBySide first second painting =
    first painting
        |> Result.andThen
            (\left ->
                second { left | values = painting.values }
                    |> Result.map (\right -> { right | values = left.values ++ right.values })
            )


kernel : Kernel -> List String -> Step
kernel aKernel params painting =
    if not (isMap aKernel) then
        Err ("'" ++ aKernel.name ++ "' is not a map kernel (one output per input, no carried state)")

    else if List.length painting.values /= aKernel.inputWidth then
        Err ("'" ++ aKernel.name ++ "' expects " ++ String.fromInt aKernel.inputWidth ++ " inputs, given " ++ String.fromInt (List.length painting.values))

    else
        Ok (withKernel aKernel params painting)


withKernel : Kernel -> List String -> Painting -> Painting
withKernel aKernel params painting =
    let
        number =
            painting.kernels

        slots =
            kernelSlots number params painting.values

        stateLet i initial =
            "  let " ++ slots.state i ++ " = " ++ Wgsl.expression slots initial ++ ";"
    in
    { kernels = number + 1
    , lines =
        List.concat
            [ painting.lines
            , List.indexedMap stateLet aKernel.stateInit
            , [ "  // " ++ aKernel.name
              , Wgsl.statements slots "  " aKernel.body
              ]
            ]
    , values = List.map (emitted number) (List.range 0 (aKernel.outputWidth - 1))
    }


kernelSlots : Int -> List String -> List String -> Slots
kernelSlots number params token =
    let
        emittedLet indent i value =
            indent ++ "let " ++ emitted number i ++ " = " ++ value ++ ";"
    in
    { param = Wgsl.nth params
    , state = \i -> own number ("state" ++ String.fromInt i)
    , input = Wgsl.nth token
    , local = \name -> own number (Wgsl.local name)
    , emit = \indent values -> String.join "\n" (List.indexedMap (emittedLet indent) values)
    , feed = \_ _ -> ""
    , tailFeed = \_ _ -> ""
    }


{-| A name that belongs to the kernel of that number: `s3_vx`.
-}
own : Int -> String -> String
own number name =
    "s" ++ String.fromInt number ++ "_" ++ name


emitted : Int -> Int -> String
emitted number slot =
    own number ("out" ++ String.fromInt slot)


{-| Whether a kernel gives one token for each it takes, and keeps and feeds nothing.
-}
isMap : Kernel -> Bool
isMap aKernel =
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
    case List.reverse aKernel.body of
        last :: before ->
            List.isEmpty aKernel.prologue
                && List.isEmpty aKernel.flush
                && isEmit last
                && not (List.any (\statement -> isEmit statement || keepsOrFeeds statement) (Ir.allStatements before))

        [] ->
            False


{-| What a pipeline gives a stage for its parameters, as WGSL over the pipeline's own.
-}
arguments : List String -> List (List ScalarExpr) -> Result String (List String)
arguments params args =
    let
        overPipelines argument =
            Wgsl.overParams (Wgsl.nth params) argument
                |> Result.mapError (\kind -> "pipeline " ++ kind)
    in
    Results.traverse overPipelines (List.concat args)


inTurn : List Step -> Step
inTurn steps painting =
    Results.fold (\step soFar -> step soFar) painting steps

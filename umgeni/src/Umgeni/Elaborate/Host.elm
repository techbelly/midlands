module Umgeni.Elaborate.Host exposing (fieldNames, forPipelines, programInfo)

{-| What the equations ask of the program.

The equations do not hold the program. When they need to know something
about it (the shape of a type, a process's stream types, a template's
body) they call a function they were given, and these are those functions.
What the equations pass and take back is mooi's data, so each function
here reads its arguments into the compiler's own types, asks
Umgeni.Elaborate.Declared, and writes the answer out as data again.

-}

import Dict exposing (Dict)
import Mooi exposing (Error, Value(..), andThen, fn1, fn2, fn3, pure1, pure2, pure3)
import Mooi.Data as Data exposing (text)
import Mooi.Prelude
import Nile.Ast as A
import Nile.Decode
import Nile.Encode
import Umgeni.Elaborate.Declared as Declared exposing (Declared)
import Umgeni.Meaning as Meaning
import Umgeni.Shape as Shape exposing (Shape(..))
import Umgeni.Staged as Staged exposing (Semantics, Staging, V)



-- FOR NILE.MOOI


{-| What nile.mooi may ask, whoever reads it (Umgeni.Meaning writes it out
for the equations).
-}
programInfo : Declared -> Meaning.ProgramInfo
programInfo declared =
    { resolve = Declared.shapeOf declared
    , ops = declared.ops
    , params = \name -> Maybe.map (paramShapes declared) (Dict.get name declared.processes)
    }


{-| A process's parameters' shapes, one for each name.
-}
paramShapes : Declared -> A.Process -> Result String (List Shape)
paramShapes declared process =
    Declared.paramGroups declared process
        |> Result.map (List.concatMap (\group -> List.map (always group.shape) group.names))



-- FOR SUGAR.MOOI


{-| The field names of a record type, for sugar's patterns.
-}
fieldNames : Declared -> V
fieldNames declared =
    fn1
        (\type_ ->
            Meaning.hostFunction
                (Meaning.shapeAsked (Declared.shapeOf declared) type_
                    |> Result.map (\shape -> List (List.map Str (namesOf shape)))
                )
        )


namesOf : Shape -> List String
namesOf shape =
    case shape of
        Record _ fields ->
            List.map (.name >> Maybe.withDefault "") fields

        Real ->
            []



-- FOR PIPELINES.MOOI


{-| What pipelines.mooi is given: the program to ask about (`P`), and
environments for the names in scope and for the processes a template was
handed. A template's process argument is always written out where the
pipeline is built, so it is a closure (the argument's pipeline and the
caller's scope) and a use of the parameter splices that pipeline in. No
process is a value at run time.
-}
forPipelines : Declared -> Semantics -> Dict String V
forPipelines declared semantics =
    Dict.union
        (Dict.fromList
            [ ( "P", program declared semantics )
            , ( "R", Shape.encode Real )
            , ( "empty", Meaning.noNames )
            , ( "bind", pure3 Meaning.bind )
            , ( "noProcs", Meaning.noNames )
            , ( "bindProc", pure3 Meaning.bind )
            , ( "lookupProc", pure2 Meaning.lookup )
            ]
        )
        Mooi.Prelude.prelude


program : Declared -> Semantics -> V
program declared semantics =
    let
        ofShape shape answer =
            shapeGiven shape |> andThen (\given -> Meaning.hostFunction (answer given))

        shapeOfType type_ =
            Result.map Shape.encode (Meaning.shapeAsked (Declared.shapeOf declared) type_)
    in
    Data.record
        [ ( "field", fn2 (\shape name -> ofShape shape (\given -> field given (text name))) )
        , ( "realField", fn3 (\shape name what -> ofShape shape (\given -> realField given (text name) (text what))) )
        , ( "expr", fn2 (\expr environment -> workedOutApart (Staged.stageExpr semantics expr environment)) )
        , ( "type", fn1 (\type_ -> Meaning.hostFunction (shapeOfType type_)) )
        , ( "stream", pure1 (\name -> stream declared (text name)) )
        , ( "known", pure1 (\name -> Bool (Dict.member (text name) declared.streams)) )
        , ( "template", pure1 (\name -> template declared (text name)) )
        , ( "isStream", pure1 (\type_ -> Bool (isStream declared type_)) )
        ]


shapeGiven : V -> Mooi.M Staging Shape
shapeGiven value =
    case Shape.decode value of
        Just shape ->
            Mooi.succeed shape

        Nothing ->
            Mooi.broken "the semantics gave something that is not a shape"


{-| Where a field is among a shape's leaves, and its shape.
-}
field : Shape -> String -> Result String V
field shape name =
    Shape.fieldInfo shape name
        |> Result.map
            (\found -> Data.record [ ( "offset", Num (toFloat found.offset) ), ( "shape", Shape.encode found.shape ) ])


realField : Shape -> String -> String -> Result String V
realField shape name what =
    Shape.realField shape name what |> Result.map (\offset -> Num (toFloat offset))


{-| An answer worked out apart from what is running (from nothing, for its
value alone), handed back into it.
-}
workedOutApart : Result Error a -> Mooi.M s a
workedOutApart result state =
    Result.map (\answer -> ( answer, state )) result


{-| A process's stream types, or the missing value if it has no plain ones.
-}
stream : Declared -> String -> V
stream declared name =
    case Dict.get name declared.streams of
        Just (Just plain) ->
            Data.record [ ( "input", Shape.encode plain.input ), ( "output", Shape.encode plain.output ) ]

        _ ->
            Null


{-| A template by name, as syntax to be written out where it is used; the
missing value for any other name.
-}
template : Declared -> String -> V
template declared name =
    case Dict.get name declared.processes of
        Just process ->
            if Declared.isTemplate declared process then
                asSyntax process

            else
                Null

        Nothing ->
            Null


asSyntax : A.Process -> V
asSyntax process =
    let
        pipeline =
            Declared.pipelineBody process
                |> Maybe.map (\elements -> List (List.map Nile.Encode.pipelineElem elements))
    in
    Data.record
        [ ( "name", Str process.name )
        , ( "params", List (List.map Nile.Encode.param (Maybe.withDefault [] process.params)) )
        , ( "pipeline", Maybe.withDefault Null pipeline )
        ]


isStream : Declared -> V -> Bool
isStream declared type_ =
    Maybe.withDefault False (Maybe.map (Declared.isProcessType declared) (Nile.Decode.type_ type_))

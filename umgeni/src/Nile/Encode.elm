module Nile.Encode exposing (expr, module_, param, pattern, pipelineElem, process, statement, type_)

{-| The syntax tree as plain data: each node a record with its `kind`, as
the equations that say what Nile means (and anything else that reads the
tree as data) expect it.
-}

import Mooi exposing (Value(..))
import Mooi.Data exposing (node, record)
import Nile.Ast as A


list : (a -> Value s) -> List a -> Value s
list encode items =
    List (List.map encode items)


{-| What may be absent is the missing value when it is.
-}
maybe : (a -> Value s) -> Maybe a -> Value s
maybe encode optional =
    Maybe.withDefault Null (Maybe.map encode optional)


module_ : A.Module -> Value s
module_ declarations =
    node "module" [ ( "decls", list topLevel declarations ) ]


topLevel : A.TopLevel -> Value s
topLevel declaration =
    case declaration of
        A.TypeDef name definition ->
            node "typeDef" [ ( "name", Str name ), ( "type", type_ definition ) ]

        A.ProcessTypeDef name params definition ->
            node "processTypeDef"
                [ ( "name", Str name )
                , ( "params", maybe (list param) params )
                , ( "type", processType definition )
                ]

        A.Operator definition ->
            operator definition

        A.ProcessDef definition ->
            process definition



-- TYPES


type_ : A.Type -> Value s
type_ aType =
    case aType of
        A.NamedType name ->
            node "namedType" [ ( "name", Str name ) ]

        A.TupleType elements ->
            node "tupleType" [ ( "elements", list type_ elements ) ]

        A.RecordType fields ->
            node "recordType" [ ( "fields", list param fields ) ]


param : A.Param -> Value s
param group =
    record [ ( "names", list Str group.names ), ( "type", type_ group.type_ ) ]


processType : A.ProcessType -> Value s
processType aType =
    case aType of
        A.StreamType input output ->
            node "streamType" [ ( "input", type_ input ), ( "output", type_ output ) ]

        A.NamedProcess name ->
            node "namedType" [ ( "name", Str name ) ]



-- OPERATORS AND PROCESSES


operator : A.OpDef -> Value s
operator definition =
    node "opDef"
        [ ( "fixity", Str (fixity definition.fixity) )
        , ( "op", Str definition.op )
        , ( "closeOp", maybe Str definition.closeOp )
        , ( "params", list operand definition.params )
        , ( "resultType", type_ definition.resultType )
        , ( "body", expr definition.body )
        ]


fixity : A.Fixity -> String
fixity placing =
    case placing of
        A.Infix ->
            "infix"

        A.Prefix ->
            "prefix"

        A.Outfix ->
            "outfix"


operand : A.Operand -> Value s
operand named =
    record [ ( "name", Str named.name ), ( "type", type_ named.type_ ) ]


process : A.Process -> Value s
process definition =
    node "process"
        [ ( "name", Str definition.name )
        , ( "params", maybe (list param) definition.params )
        , ( "type", processType definition.type_ )
        , ( "prologue", list statement definition.prologue )
        , ( "forAlls", list forAll definition.forAlls )
        , ( "flush", list statement definition.flush )
        ]


forAll : A.ForAll -> Value s
forAll arm =
    node "forAll"
        [ ( "pattern", pattern arm.pattern )
        , ( "cons", cons arm.cons )
        , ( "consKey", consKey arm.cons )
        , ( "scan", maybe scan arm.scan )
        , ( "body", list statement arm.body )
        ]


{-| What a ∀ takes along with its item: nothing, the pattern for the item
after it, or "end" where it asks for the last item (`∷ ∅`).
-}
cons : A.Cons -> Value s
cons taken =
    case taken of
        A.NoCons ->
            Null

        A.ConsPattern next _ ->
            pattern next

        A.ConsEnd ->
            Str "end"


{-| The key of `∷ next by @key`, where there is one.
-}
consKey : A.Cons -> Value s
consKey taken =
    case taken of
        A.ConsPattern _ key ->
            maybe Str key

        _ ->
            Null


scan : A.Scan -> Value s
scan running =
    record
        [ ( "name", Str running.name )
        , ( "op", Str running.op )
        , ( "expr", expr running.expr )
        , ( "keys", list Str running.keys )
        ]



-- STATEMENTS


statement : A.Statement -> Value s
statement aStatement =
    case aStatement of
        A.Out values ->
            node "out" [ ( "exprs", list expr values ) ]

        A.In values ->
            node "in" [ ( "exprs", list expr values ) ]

        A.If condition whenTrue whenFalse ->
            node "if"
                [ ( "cond", expr condition )
                , ( "then", list statement whenTrue )
                , ( "else", maybe (list statement) whenFalse )
                ]

        A.Forward pipeline ->
            node "forward" [ ( "pipeline", list pipelineElem pipeline ) ]

        A.Decl name declared value ->
            node "decl" [ ( "name", Str name ), ( "type", maybe type_ declared ), ( "value", expr value ) ]

        A.Assign name value ->
            node "assign" [ ( "name", Str name ), ( "value", expr value ) ]

        A.PatAssign names value ->
            node "patAssign" [ ( "pattern", pattern names ), ( "value", expr value ) ]


pattern : A.Pattern -> Value s
pattern aPattern =
    case aPattern of
        A.VarPat name ->
            node "varPat" [ ( "name", Str name ) ]

        A.WildcardPat ->
            node "wildcardPat" []

        A.TuplePat elements ->
            node "tuplePat" [ ( "elements", list pattern elements ) ]



-- PIPELINES


pipelineElem : A.PipelineElem -> Value s
pipelineElem element =
    case element of
        A.GroupBy keys stable ->
            node "groupBy" [ ( "keys", list Str keys ), ( "stable", Bool stable ) ]

        A.ReduceBy keys fields ->
            node "reduceBy" [ ( "keys", list Str keys ), ( "fields", list reduction fields ) ]

        A.StageApp name arguments ->
            node "stageApp" [ ( "name", Str name ), ( "args", list stageArg arguments ) ]

        A.StageRef name ->
            node "stageRef" [ ( "name", Str name ) ]

        A.IdentityPipeline ->
            node "identityPipeline" []


reduction : A.Reduction -> Value s
reduction field =
    record [ ( "name", Str field.name ), ( "op", Str field.op ) ]


stageArg : A.StageArg -> Value s
stageArg argument =
    case argument of
        A.ArgExpr value ->
            expr value

        A.ArgStage stage ->
            pipelineElem stage

        A.ArgPipeline elements ->
            node "pipelineArg" [ ( "elements", list pipelineElem elements ) ]



-- EXPRESSIONS


expr : A.Expr -> Value s
expr expression =
    case expression of
        A.Num value ->
            node "num" [ ( "value", Num value ) ]

        A.Var name ->
            node "var" [ ( "name", Str name ) ]

        A.BinOp op left right ->
            node "binOp" [ ( "op", Str op ), ( "left", expr left ), ( "right", expr right ) ]

        A.UnOp op argument ->
            node "unOp" [ ( "op", Str op ), ( "operand", expr argument ) ]

        A.Cond cases otherwise ->
            node "cond" [ ( "cases", list case_ cases ), ( "otherwise", expr otherwise ) ]

        A.Tuple elements ->
            node "tuple" [ ( "elements", list expr elements ) ]

        A.Field object field ->
            node "field" [ ( "object", expr object ), ( "field", Str field ) ]

        A.Typed value asType ->
            node "typed" [ ( "expr", expr value ), ( "type", type_ asType ) ]

        A.Offset field ->
            node "offset" [ ( "field", Str field ) ]


case_ : A.Case -> Value s
case_ { value, condition } =
    record [ ( "value", expr value ), ( "cond", expr condition ) ]

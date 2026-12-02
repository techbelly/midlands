module Nile.Encode exposing (expr, module_, param, pattern, pipelineElem, process, stmt, type_)

{-| The syntax tree as plain data: each node a record with its `kind`, as
the equations that say what Nile means (and anything else that reads the
tree as data) expect it.
-}

import Dict
import Mooi exposing (Value(..))
import Nile.Ast as A


node : String -> List ( String, Value s ) -> Value s
node kind fields =
    Rec (Dict.fromList (( "kind", Str kind ) :: fields))


record : List ( String, Value s ) -> Value s
record fields =
    Rec (Dict.fromList fields)


list : (a -> Value s) -> List a -> Value s
list f xs =
    List (List.map f xs)


maybe : (a -> Value s) -> Maybe a -> Value s
maybe f m =
    Maybe.withDefault Null (Maybe.map f m)


module_ : A.Module -> Value s
module_ decls =
    node "module" [ ( "decls", list topLevel decls ) ]


topLevel : A.TopLevel -> Value s
topLevel decl =
    case decl of
        A.TypeDef name t ->
            node "typeDef" [ ( "name", Str name ), ( "type", type_ t ) ]

        A.ProcessTypeDef name params t ->
            node "processTypeDef" [ ( "name", Str name ), ( "params", maybe (list param) params ), ( "type", processType t ) ]

        A.Operator d ->
            node "opDef"
                [ ( "fixity"
                  , Str
                        (case d.fixity of
                            A.Infix ->
                                "infix"

                            A.Prefix ->
                                "prefix"

                            A.Outfix ->
                                "outfix"
                        )
                  )
                , ( "op", Str d.op )
                , ( "closeOp", maybe Str d.closeOp )
                , ( "params", list (\( name, t ) -> record [ ( "name", Str name ), ( "type", type_ t ) ]) d.params )
                , ( "resultType", type_ d.resultType )
                , ( "body", expr d.body )
                ]

        A.ProcessDef p ->
            process p


process : A.Process -> Value s
process p =
    node "process"
        [ ( "name", Str p.name )
        , ( "params", maybe (list param) p.params )
        , ( "type", processType p.type_ )
        , ( "prologue", list stmt p.prologue )
        , ( "forAlls", list forAll p.forAlls )
        , ( "flush", list stmt p.flush )
        ]


type_ : A.Type -> Value s
type_ t =
    case t of
        A.NamedType name ->
            node "namedType" [ ( "name", Str name ) ]

        A.TupleType elements ->
            node "tupleType" [ ( "elements", list type_ elements ) ]

        A.RecordType fields ->
            node "recordType" [ ( "fields", list param fields ) ]


param : A.Param -> Value s
param p =
    record [ ( "names", list Str p.names ), ( "type", type_ p.type_ ) ]


processType : A.ProcessType -> Value s
processType t =
    case t of
        A.StreamType input output ->
            node "streamType" [ ( "input", type_ input ), ( "output", type_ output ) ]

        A.NamedProcess name ->
            node "namedType" [ ( "name", Str name ) ]


forAll : A.ForAll -> Value s
forAll f =
    node "forAll"
        [ ( "pattern", pattern f.pattern )
        , ( "cons"
          , case f.cons of
                A.NoCons ->
                    Null

                A.ConsPattern p _ ->
                    pattern p

                A.ConsEnd ->
                    Str "end"
          )
        , ( "consKey"
          , case f.cons of
                A.ConsPattern _ key ->
                    maybe Str key

                _ ->
                    Null
          )
        , ( "scan", maybe (\s -> record [ ( "name", Str s.name ), ( "op", Str s.op ), ( "expr", expr s.expr ), ( "key", Str s.key ) ]) f.scan )
        , ( "body", list stmt f.body )
        ]


stmt : A.Stmt -> Value s
stmt st =
    case st of
        A.Out exprs ->
            node "out" [ ( "exprs", list expr exprs ) ]

        A.In exprs ->
            node "in" [ ( "exprs", list expr exprs ) ]

        A.If cond then_ else_ ->
            node "if" [ ( "cond", expr cond ), ( "then", list stmt then_ ), ( "else", maybe (list stmt) else_ ) ]

        A.Forward pipeline ->
            node "forward" [ ( "pipeline", list pipelineElem pipeline ) ]

        A.Decl name t value ->
            node "decl" [ ( "name", Str name ), ( "type", maybe type_ t ), ( "value", expr value ) ]

        A.Assign name value ->
            node "assign" [ ( "name", Str name ), ( "value", expr value ) ]

        A.PatAssign p value ->
            node "patAssign" [ ( "pattern", pattern p ), ( "value", expr value ) ]


pattern : A.Pattern -> Value s
pattern p =
    case p of
        A.VarPat name ->
            node "varPat" [ ( "name", Str name ) ]

        A.WildcardPat ->
            node "wildcardPat" []

        A.TuplePat elements ->
            node "tuplePat" [ ( "elements", list pattern elements ) ]


pipelineElem : A.PipelineElem -> Value s
pipelineElem e =
    case e of
        A.GroupBy keys stable ->
            node "groupBy" [ ( "keys", list Str keys ), ( "stable", Bool stable ) ]

        A.ReduceBy keys fields ->
            node "reduceBy" [ ( "keys", list Str keys ), ( "fields", list (\( name, op ) -> record [ ( "name", Str name ), ( "op", Str op ) ]) fields ) ]

        A.StageApp name args ->
            node "stageApp" [ ( "name", Str name ), ( "args", list stageArg args ) ]

        A.StageRef name ->
            node "stageRef" [ ( "name", Str name ) ]

        A.IdentityPipeline ->
            node "identityPipeline" []


stageArg : A.StageArg -> Value s
stageArg arg =
    case arg of
        A.ArgExpr e ->
            expr e

        A.ArgStage e ->
            pipelineElem e

        A.ArgPipeline elements ->
            node "pipelineArg" [ ( "elements", list pipelineElem elements ) ]


expr : A.Expr -> Value s
expr e =
    case e of
        A.Num value ->
            node "num" [ ( "value", Num value ) ]

        A.Var name ->
            node "var" [ ( "name", Str name ) ]

        A.BinOp op left right ->
            node "binOp" [ ( "op", Str op ), ( "left", expr left ), ( "right", expr right ) ]

        A.UnOp op operand ->
            node "unOp" [ ( "op", Str op ), ( "operand", expr operand ) ]

        A.Cond cases otherwise ->
            node "cond" [ ( "cases", list (\( value, cond ) -> record [ ( "value", expr value ), ( "cond", expr cond ) ]) cases ), ( "otherwise", expr otherwise ) ]

        A.Tuple elements ->
            node "tuple" [ ( "elements", list expr elements ) ]

        A.Field object field ->
            node "field" [ ( "object", expr object ), ( "field", Str field ) ]

        A.Typed inner t ->
            node "typed" [ ( "expr", expr inner ), ( "type", type_ t ) ]

        A.Offset field ->
            node "offset" [ ( "field", Str field ) ]

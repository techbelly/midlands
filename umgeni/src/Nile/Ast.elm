module Nile.Ast exposing
    ( Case
    , Cons(..)
    , Expr(..)
    , Fixity(..)
    , ForAll
    , Module
    , OpDef
    , Operand
    , Param
    , Pattern(..)
    , PipelineElem(..)
    , Process
    , ProcessType(..)
    , Reduction
    , Scan
    , StageArg(..)
    , Statement(..)
    , TopLevel(..)
    , Type(..)
    )


type alias Module =
    List TopLevel


type TopLevel
    = TypeDef String Type
    | ProcessTypeDef String (Maybe (List Param)) ProcessType
    | Operator OpDef
    | ProcessDef Process


type Type
    = NamedType String
    | TupleType (List Type)
    | RecordType (List Param)


{-| Names that share a type: `A, B : Point`.
-}
type alias Param =
    { names : List String
    , type_ : Type
    }


type ProcessType
    = StreamType Type Type
    | NamedProcess String


type Fixity
    = Infix
    | Prefix
    | Outfix


type alias OpDef =
    { fixity : Fixity
    , op : String
    , closeOp : Maybe String
    , params : List Operand
    , resultType : Type
    , body : Expr
    }


type alias Operand =
    { name : String
    , type_ : Type
    }


type alias Process =
    { name : String
    , params : Maybe (List Param)
    , type_ : ProcessType
    , prologue : List Statement
    , forAlls : List ForAll
    , flush : List Statement
    }


type alias ForAll =
    { pattern : Pattern
    , cons : Cons
    , scan : Maybe Scan
    , body : List Statement
    }


{-| A plain ∀; `p ∷ q`, perhaps `by @key`; or `p ∷ ∅`.
-}
type Cons
    = NoCons
    | ConsPattern Pattern (Maybe String)
    | ConsEnd


{-| `with H = +[ h ] by @y`, or `by (@y, @x)`
-}
type alias Scan =
    { name : String
    , op : String
    , expr : Expr
    , keys : List String
    }


type Statement
    = Out (List Expr)
    | In (List Expr)
    | If Expr (List Statement) (Maybe (List Statement))
    | Forward (List PipelineElem)
    | Decl String (Maybe Type) Expr
    | Assign String Expr
    | PatAssign Pattern Expr


type Pattern
    = VarPat String
    | WildcardPat
    | TuplePat (List Pattern)


type PipelineElem
    = GroupBy (List String) Bool
    | ReduceBy (List String) (List Reduction)
    | StageApp String (List StageArg)
    | StageRef String
    | IdentityPipeline


{-| `a ⊕ +`: a field of the items grouped together, and the operator that makes one value of theirs.
-}
type alias Reduction =
    { name : String
    , op : String
    }


type StageArg
    = ArgExpr Expr
    | ArgStage PipelineElem
    | ArgPipeline (List PipelineElem)


type Expr
    = Num Float
    | Var String
    | BinOp String Expr Expr
    | UnOp String Expr
    | Cond (List Case) Expr
    | Tuple (List Expr)
    | Field Expr String
    | Typed Expr Type
    | Offset String


type alias Case =
    { value : Expr
    , condition : Expr
    }

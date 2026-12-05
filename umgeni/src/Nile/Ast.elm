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

{-| Nile's syntax tree: what a source file says, before anything is asked
about what it means.
-}


type alias Module =
    List TopLevel


type TopLevel
    = TypeDef String Type
    | ProcessTypeDef String (Maybe (List Param)) ProcessType
    | Operator OpDef
    | ProcessDef Process



-- TYPES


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



-- OPERATORS AND PROCESSES


type Fixity
    = Infix
    | Prefix
    | Outfix


type alias OpDef =
    { fixity : Fixity
    , op : String -- for outfix, the opening glyphs
    , closeOp : Maybe String
    , params : List Operand
    , resultType : Type
    , body : Expr
    }


{-| What an operator is applied to, as its definition names it: `(a : Point)`.
-}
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



-- STATEMENTS


type Statement
    = Out (List Expr)
    | In (List Expr)
    | If Expr (List Statement) (Maybe (List Statement))
    | Forward (List PipelineElem)
    | Decl String (Maybe Type) Expr
    | Assign String Expr -- x' = e, the name without its prime
    | PatAssign Pattern Expr


type Pattern
    = VarPat String
    | WildcardPat
    | TuplePat (List Pattern)



-- PIPELINES


type PipelineElem
    = GroupBy (List String) Bool
    | ReduceBy (List String) (List Reduction)
    | StageApp String (List StageArg)
    | StageRef String
    | IdentityPipeline


{-| `a ⊕ +`: a field of the items grouped together, and the operator that
makes one value of all theirs.
-}
type alias Reduction =
    { name : String
    , op : String
    }


type StageArg
    = ArgExpr Expr
    | ArgStage PipelineElem
    | ArgPipeline (List PipelineElem)



-- EXPRESSIONS


type Expr
    = Num Float
    | Var String
    | BinOp String Expr Expr
    | UnOp String Expr -- the whole shape: -_ √_ |_| ⌊_⌋
    | Cond (List Case) Expr -- value if condition, …, otherwise
    | Tuple (List Expr)
    | Field Expr String
    | Typed Expr Type
    | Offset String


{-| One `value if condition` of a conditional.
-}
type alias Case =
    { value : Expr
    , condition : Expr
    }

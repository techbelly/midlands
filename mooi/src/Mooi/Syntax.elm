module Mooi.Syntax exposing (Binding, Clause, Expr(..), FieldInit(..), Lit(..), Pat(..))


type Lit
    = LNull
    | LBool Bool
    | LNum Float
    | LStr String


type Pat
    = PAs String Pat
    | PNode String (List ( String, Pat ))
    | PList (List Pat) (Maybe String)
    | PWild
    | PLit Lit
    | PVar String


type Expr
    = Lam (List Pat) Expr
    | Let (List Binding) Expr
    | If Expr Expr Expr
    | Bin String Expr Expr
    | App Expr Expr
    | Field Expr String
    | ListOf (List Expr)
    | Record (Maybe String) (List FieldInit)
    | Lit Lit
    | Var String


type alias Binding =
    { pat : Pat
    , value : Expr
    }


type FieldInit
    = Spread Expr
    | Named String Expr


type alias Clause =
    { pats : List Pat
    , guard : Maybe Expr
    , body : Expr
    }

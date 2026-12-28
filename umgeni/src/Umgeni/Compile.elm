module Umgeni.Compile exposing (Compiled, Library, Options, Target(..), compile, defaults, library)

import Nile.Ast
import Nile.Parse
import Umgeni.Elaborate as Elaborate
import Umgeni.Ir as Ir
import Umgeni.Js as Js
import Umgeni.Pass.Derivative as Derivative
import Umgeni.Pass.Fold as Fold
import Umgeni.Pass.Fuse as Fuse
import Umgeni.Pass.Prune as Prune
import Umgeni.Pass.Share as Share
import Umgeni.Pass.Tail as Tail


type Target
    = JavaScript
    | WebAssembly


{-| `directions` above 0 asks for the derivative in so many directions; `share` also folds and prunes.
-}
type alias Options =
    { target : Target
    , directions : Int
    , fuse : Bool
    , share : Bool
    , tail : Bool
    , boolCond : Bool
    , countOps : Bool
    }


defaults : Options
defaults =
    { target = JavaScript
    , directions = 0
    , fuse = True
    , share = True
    , tail = True
    , boolCond = True
    , countOps = False
    }


type alias Library =
    { ir : Ir.Module
    , unsupported : List Ir.Refusal
    , templates : List String
    , modules : List Nile.Ast.Module
    }


{-| A library with the JavaScript generated from it, in `source`.
-}
type alias Compiled =
    { source : String
    , ir : Ir.Module
    , unsupported : List Ir.Refusal
    , templates : List String
    , modules : List Nile.Ast.Module
    }


{-| Nile sources to IR, by the equations, with the passes the options ask for done.
-}
library : Options -> Elaborate.Sources -> List String -> Result String Library
library options equations sources =
    Nile.Parse.parseProgram sources
        |> Result.andThen (elaborate equations)
        |> Result.andThen (derivativeIfAsked options)
        |> Result.map (\made -> { made | ir = passes options made.ir })


compile : Options -> Elaborate.Sources -> List String -> Result String Compiled
compile options equations sources =
    library options equations sources
        |> Result.andThen (withJavaScript options)


elaborate : Elaborate.Sources -> List Nile.Ast.Module -> Result String Library
elaborate equations modules =
    let
        asLibrary outcome =
            { ir = outcome.ir
            , unsupported = outcome.unsupported
            , templates = outcome.templates
            , modules = modules
            }
    in
    Result.map asLibrary (Elaborate.elaborate equations modules)


derivativeIfAsked : Options -> Library -> Result String Library
derivativeIfAsked options made =
    let
        itsDerivative derived =
            { made | ir = derived.ir, unsupported = made.unsupported ++ derived.unsupported }
    in
    if options.directions > 0 then
        Result.map itsDerivative (Derivative.derivative options.directions made.ir)

    else
        Ok made


withJavaScript : Options -> Library -> Result String Compiled
withJavaScript options made =
    let
        compiled source =
            { source = source
            , ir = made.ir
            , unsupported = made.unsupported
            , templates = made.templates
            , modules = made.modules
            }
    in
    Js.generate { wasm = options.target == WebAssembly, boolCond = options.boolCond, countOps = options.countOps } made.ir
        |> Result.map compiled


passes : Options -> Ir.Module -> Ir.Module
passes options =
    pass options.fuse Fuse.fuse
        >> pass options.share (Fold.fold >> Share.share >> Prune.prune)
        >> pass options.tail Tail.tail


pass : Bool -> (a -> a) -> a -> a
pass wanted f =
    if wanted then
        f

    else
        identity

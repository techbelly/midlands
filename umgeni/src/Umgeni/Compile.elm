module Umgeni.Compile exposing (Compiled, Library, Options, Target(..), compile, defaults, library)

{-| The compiler, end to end:

    Nile source
        → syntax tree          Nile.Parse
        → IR                   Umgeni.Elaborate, by the equations that say what Nile means
        → its derivative       Umgeni.Pass.Derivative, if asked
        → fused, folded, shared, pruned, tail feeds marked
        → JavaScript           Umgeni.Js, with WebAssembly inside if asked

What each step makes is plain data and is given back with the source, so
that a host can show any of it. `library` stops at the IR, for the back
ends that are not JavaScript (Umgeni.Gpu) and for running it as it stands
(Umgeni.Run).

-}

import Nile.Ast
import Nile.Parse
import Umgeni.Elaborate as Elaborate
import Umgeni.Ir as Ir
import Umgeni.Js as Js
import Umgeni.Pass.Derivative as Derivative exposing (Refusal)
import Umgeni.Pass.Fold as Fold
import Umgeni.Pass.Fuse as Fuse
import Umgeni.Pass.Prune as Prune
import Umgeni.Pass.Share as Share
import Umgeni.Pass.Tail as Tail


type Target
    = JavaScript
    | WebAssembly -- where it can be, and JavaScript for the rest


type alias Options =
    { target : Target
    , directions : Int -- the library as its own derivative in so many directions; 0 for the library itself
    , fuse : Bool
    , share : Bool -- fold constants, share what repeats, prune what is not read
    , tail : Bool
    , boolCond : Bool
    , countOps : Bool
    }


{-| Every pass on. Measured on a paragraph of text, the scalar passes cut
the IR operations done by about a quarter and fusion the time by a tenth.
-}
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


{-| A library as IR, with every pass done: what each back end starts from.
-}
type alias Library =
    { ir : Ir.Module
    , unsupported : List Refusal -- processes that did not compile, and why
    , templates : List String -- processes with process-typed parameters: instantiated where they are used
    , modules : List Nile.Ast.Module -- a syntax tree for each source
    }


{-| The same, with the JavaScript generated from it.
-}
type alias Compiled =
    { source : String
    , ir : Ir.Module
    , unsupported : List Refusal
    , templates : List String
    , modules : List Nile.Ast.Module
    }


{-| Nile source to IR. JavaScript and WebAssembly are generated from this
(`compile`), and so are a plan for the GPU (Umgeni.Gpu.Lower) and a texture
(Umgeni.Gpu.Texture); Umgeni.Run runs it as it stands.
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


{-| The syntax trees as IR, by the equations, before any pass.
-}
elaborate : Elaborate.Sources -> List Nile.Ast.Module -> Result String Library
elaborate equations modules =
    let
        refusal ( name, reason ) =
            { name = name, reason = reason }

        asLibrary outcome =
            { ir = outcome.ir
            , unsupported = List.map refusal outcome.unsupported
            , templates = outcome.templates
            , modules = modules
            }
    in
    Result.map asLibrary (Elaborate.elaborate equations modules)


{-| The library asked for: itself, or its derivative in so many directions,
without the processes that have none.
-}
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


{-| In this order. Fusion first, since it is the only pass that moves
kernels. Folding before sharing, so that what is shared is what is left;
pruning after, since a shared `let` may be the last reader of a dead one.
-}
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

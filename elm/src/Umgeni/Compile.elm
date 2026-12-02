module Umgeni.Compile exposing (Compiled, Options, Target(..), compile, defaults)

{-| The compiler, end to end:

    Nile source
        → syntax tree          Nile.Parse
        → IR                   Umgeni.Elaborate, by the equations that say what Nile means
        → its derivative       Umgeni.Pass.Derivative, if asked
        → fused, folded, shared, pruned, tail feeds marked
        → JavaScript           Umgeni.Js, with WebAssembly inside if asked

Every stage's result is plain data and is given back with the source, so
that a host can show any of it.

-}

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


type alias Compiled =
    { source : String -- the generated JavaScript
    , ir : Ir.Module -- what it was generated from
    , unsupported : List ( String, String ) -- processes that did not compile, and why
    , templates : List String -- processes with process-typed parameters: instantiated where they are used
    , modules : List Nile.Ast.Module
    }


compile : Options -> Elaborate.Sources -> List String -> Result String Compiled
compile options equations sources =
    Nile.Parse.parseProgram sources
        |> Result.andThen
            (\modules ->
                Elaborate.elaborate equations modules
                    |> Result.andThen
                        (\elaborated ->
                            asked options elaborated.ir
                                |> Result.andThen
                                    (\derived ->
                                        let
                                            ir =
                                                passes options derived.ir
                                        in
                                        Js.generate { wasm = options.target == WebAssembly, boolCond = options.boolCond, countOps = options.countOps } ir
                                            |> Result.map
                                                (\source ->
                                                    { source = source
                                                    , ir = ir
                                                    , unsupported = elaborated.unsupported ++ derived.unsupported
                                                    , templates = elaborated.templates
                                                    , modules = modules
                                                    }
                                                )
                                    )
                        )
            )


{-| The library asked for: itself, or its derivative in so many directions,
with the processes that have none.
-}
asked : Options -> Ir.Module -> Result String { ir : Ir.Module, unsupported : List ( String, String ) }
asked options ir =
    if options.directions > 0 then
        Derivative.derivative options.directions ir

    else
        Ok { ir = ir, unsupported = [] }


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

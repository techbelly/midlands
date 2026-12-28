module Figure.Library exposing (Flags, elaborated, process)

import Nile.Parse
import Umgeni.Elaborate
import Umgeni.Ir as Ir


type alias Flags =
    { nile : List String
    , mooi : Umgeni.Elaborate.Sources
    }


elaborated : Flags -> Result String Ir.Module
elaborated flags =
    Nile.Parse.parseProgram flags.nile
        |> Result.andThen (Umgeni.Elaborate.elaborate flags.mooi)
        |> Result.map .ir


process : String -> Ir.Module -> Maybe Ir.Process
process name library =
    List.filter (\candidate -> Ir.processName candidate == name) library.processes
        |> List.head

module Figure.Library exposing (Flags, elaborated)

{-| What a page hands a figure when it starts: Nile sources as text, in
order (types first), and the equations that say what Nile means. Elm cannot
read files, so the page fetches them (site/start.js).
-}

import Nile.Parse
import Umgeni.Elaborate
import Umgeni.Ir as Ir


type alias Flags =
    { nile : List String
    , mooi : Umgeni.Elaborate.Sources
    }


{-| The library as IR, to be run as it stands (Umgeni.Run).
-}
elaborated : Flags -> Result String Ir.Module
elaborated flags =
    Nile.Parse.parseProgram flags.nile
        |> Result.andThen (Umgeni.Elaborate.elaborate flags.mooi)
        |> Result.map .ir

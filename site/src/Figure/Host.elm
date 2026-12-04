port module Figure.Host exposing (fromHost, toHost)

{-| The two ports a figure talks to its page through. Elm cannot run the
code it generates, read a font or fill a canvas; the page can
(site/host.js, which says what may be asked). A figure asks through
`toHost` and is answered through `fromHost`, each answer carrying the id of
what was asked.

The figures are compiled into one file, where a port's name can be
declared only once, so they are declared here for all of them.

-}

import Json.Decode as D
import Json.Encode as E


port toHost : E.Value -> Cmd msg


port fromHost : (D.Value -> msg) -> Sub msg

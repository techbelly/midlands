port module Figure.Host exposing (fromHost, toHost)

import Json.Decode as D
import Json.Encode as E


port toHost : E.Value -> Cmd msg


port fromHost : (D.Value -> msg) -> Sub msg

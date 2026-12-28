module Figure.Choice exposing (button)

import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE


button : { chosen : Bool, choose : msg } -> String -> Html msg
button { chosen, choose } label =
    Html.button
        [ HA.attribute "aria-pressed"
            (if chosen then
                "true"

             else
                "false"
            )
        , HE.onClick choose
        ]
        [ Html.text label ]

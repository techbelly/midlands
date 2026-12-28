module Figure.Drag exposing (Drag, Msg, Point, handle, none, subscriptions, update)

import Browser.Events
import Json.Decode as D
import Svg
import Svg.Events


type alias Point =
    { x : Float
    , y : Float
    }


{-| The point held, if one is; scale is the picture's units to a page pixel.
-}
type alias Drag id =
    Maybe
        { id : id
        , from : Point
        , pointer : Point
        , scale : Float
        }


none : Drag id
none =
    Nothing


type Msg id
    = Took id Taking
    | Moved Point
    | Released


type alias Taking =
    { pointer : Point
    , drawnWidth : Float
    }


{-| What a picture says of itself: how wide its viewBox is, and where each of its points is now.
-}
type alias Picture id =
    { width : Float
    , at : id -> Point
    }


{-| The drag after a message, and where the held point has been dragged to, if it has moved.
-}
update : Picture id -> Msg id -> Drag id -> ( Drag id, Maybe ( id, Point ) )
update picture msg drag =
    case ( msg, drag ) of
        ( Took id { pointer, drawnWidth }, _ ) ->
            ( Just { id = id, from = picture.at id, pointer = pointer, scale = picture.width / max 1 drawnWidth }, Nothing )

        ( Moved pointer, Just held ) ->
            ( drag
            , Just
                ( held.id
                , { x = held.from.x + (pointer.x - held.pointer.x) * held.scale
                  , y = held.from.y + (pointer.y - held.pointer.y) * held.scale
                  }
                )
            )

        ( Moved _, Nothing ) ->
            ( drag, Nothing )

        ( Released, _ ) ->
            ( Nothing, Nothing )


subscriptions : Drag id -> Sub (Msg id)
subscriptions drag =
    case drag of
        Nothing ->
            Sub.none

        Just _ ->
            Sub.batch
                [ Browser.Events.onMouseMove (D.map Moved mouse)
                , Browser.Events.onMouseUp (D.succeed Released)
                ]


{-| What makes an SVG element a point that can be taken.
-}
handle : id -> List (Svg.Attribute (Msg id))
handle id =
    [ Svg.Events.on "mousedown" (D.map (Took id) (taking mouse))
    , Svg.Events.on "touchstart" (D.map (Took id) (taking finger))
    , Svg.Events.on "touchmove" (D.map Moved finger)
    , Svg.Events.on "touchend" (D.succeed Released)
    , Svg.Events.on "touchcancel" (D.succeed Released)
    ]


mouse : D.Decoder Point
mouse =
    D.map2 Point (D.field "pageX" D.float) (D.field "pageY" D.float)


finger : D.Decoder Point
finger =
    D.at [ "touches", "0" ] mouse


taking : D.Decoder Point -> D.Decoder Taking
taking pointer =
    D.map2 Taking pointer (D.at [ "currentTarget", "ownerSVGElement", "clientWidth" ] D.float)

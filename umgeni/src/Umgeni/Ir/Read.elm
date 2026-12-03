module Umgeni.Ir.Read exposing (expr, stages, statements)

{-| The IR, read from what the equations leave behind.

When Nile's meaning is read with symbols (Umgeni.Staged), a number is not a
number but a description of how to work one out, and a `>>` is not done but
written down. The equations are mooi, so what they hand about and leave
behind is mooi's data: an addition is the node `bin{op: "add", a: …, b: …}`,
an emit is `emit{values: […]}`. This module makes of that data the types in
Umgeni.Ir, and says so if it is not what it should be (which would be a
mistake in the equations or in the host, not in the Nile).

-}

import Mooi exposing (Value(..))
import Mooi.Data as Data exposing (field)
import Umgeni.Ir exposing (ForwardStage(..), ScalarExpr(..), Stage(..), Statement(..))
import Umgeni.Results as Results



-- EXPRESSIONS


expr : Value s -> Result String ScalarExpr
expr value =
    case value of
        Rec _ ->
            case field "kind" value of
                Str "const" ->
                    constant (field "value" value)

                Str "param" ->
                    Result.map Param (int (field "index" value))

                Str "state" ->
                    Result.map State (int (field "index" value))

                Str "input" ->
                    Result.map Input (int (field "index" value))

                Str "local" ->
                    Result.map Local (text (field "name" value))

                Str "bin" ->
                    Result.map3 Bin (text (field "op" value)) (expr (field "a" value)) (expr (field "b" value))

                Str "un" ->
                    Result.map2 Un (text (field "op" value)) (expr (field "a" value))

                Str "select" ->
                    Result.map3 Select (expr (field "cond" value)) (expr (field "then" value)) (expr (field "else" value))

                other ->
                    Err ("no scalar expression is a " ++ Mooi.describe other)

        _ ->
            Err (misplaced value "a scalar expression")


constant : Value s -> Result String ScalarExpr
constant value =
    Result.fromMaybe ("a constant is " ++ Mooi.describe value) (Maybe.map Const (Data.number value))



-- STATEMENTS


statements : List (Value s) -> Result String (List Statement)
statements values =
    Results.traverse statement values


statement : Value s -> Result String Statement
statement value =
    case value of
        Rec _ ->
            case field "kind" value of
                Str "let" ->
                    Result.map2 Let (text (field "name" value)) (expr (field "expr" value))

                Str "assign" ->
                    Result.map2 Assign (text (field "name" value)) (expr (field "expr" value))

                Str "if" ->
                    Result.map3 If
                        (expr (field "cond" value))
                        (listOf statement (field "then" value))
                        (listOf statement (field "else" value))

                Str "emit" ->
                    Result.map Emit (listOf expr (field "values" value))

                Str "feed" ->
                    Result.map (feed (field "tail" value)) (listOf expr (field "values" value))

                Str "setState" ->
                    Result.map2 SetState (int (field "index" value)) (expr (field "expr" value))

                Str "forward" ->
                    Result.map Forward (listOf forwarded (field "stages" value))

                other ->
                    Err ("no statement is a " ++ Mooi.describe other)

        _ ->
            Err (misplaced value "a statement")


{-| A feed marked `tail` is one that nothing follows, which the IR keeps as
a statement of its own.
-}
feed : Value s -> List ScalarExpr -> Statement
feed tail =
    if Mooi.truthy tail then
        TailFeed

    else
        Feed


forwarded : Value s -> Result String ForwardStage
forwarded value =
    case value of
        Null ->
            Ok PassOn

        Rec _ ->
            Result.map2 (\name args -> Invoke { name = name, args = args })
                (text (field "name" value))
                (listOf expr (field "args" value))

        _ ->
            Err "a stage of a mid-stream ⇒ is neither a process nor (→)"



-- STAGES


stages : Value s -> Result String (List Stage)
stages =
    listOf stage


stage : Value s -> Result String Stage
stage value =
    case value of
        Rec _ ->
            case field "kind" value of
                Str "stage" ->
                    Result.map2 Named (text (field "name" value)) (listOf (listOf expr) (field "args" value))

                Str "sortBy" ->
                    Result.map SortBy (listOf int (field "keyIndexes" value))

                Str "identity" ->
                    Ok Identity

                Str "reverse" ->
                    Ok Reverse

                Str "dupCat" ->
                    branches DupCat (field "branches" value)

                Str "dupZip" ->
                    branches DupZip (field "branches" value)

                Str "groupBy" ->
                    listOf int (field "keyIndexes" value)
                        |> Result.map (\keys -> GroupBy keys (Mooi.truthy (field "stable" value)))

                Str "reduceBy" ->
                    Result.map3 ReduceBy
                        (int (field "width" value))
                        (listOf int (field "keyIndexes" value))
                        (listOf reducedField (field "fields" value))

                other ->
                    Err ("no stage is a " ++ Mooi.describe other)

        _ ->
            Err (misplaced value "a stage")


{-| A field a reduction combines, by its slot in the token, with the
operator that combines it.
-}
reducedField : Value s -> Result String ( Int, ScalarExpr )
reducedField value =
    case value of
        Rec _ ->
            Result.map2 Tuple.pair (int (field "index" value)) (expr (field "op" value))

        _ ->
            Err "a reduced field is not a record"


branches : (List Stage -> List Stage -> Stage) -> Value s -> Result String Stage
branches make value =
    case value of
        List [ first, second ] ->
            Result.map2 make (stages first) (stages second)

        _ ->
            Err "a stage that duplicates its input wants two branches"



-- NUMBERS, NAMES AND LISTS


int : Value s -> Result String Int
int value =
    Result.fromMaybe (misplaced value "a whole number") (Maybe.map round (Data.number value))


text : Value s -> Result String String
text value =
    Result.fromMaybe (misplaced value "a name") (Data.string value)


listOf : (Value s -> Result String a) -> Value s -> Result String (List a)
listOf item value =
    Result.fromMaybe (misplaced value "a list") (Data.items value)
        |> Result.andThen (Results.traverse item)


{-| The complaint that the IR has one thing where another should be.
-}
misplaced : Value s -> String -> String
misplaced found wanted =
    "the IR has " ++ Mooi.describe found ++ " where " ++ wanted ++ " should be"

module Umgeni.Ir.Read exposing (expr, stages, stmts)

{-| The IR, read from what the equations leave behind.

When Nile's meaning is read with symbols (Umgeni.Staged), a number is not a
number but a description of how to work one out, and a `>>` is not done but
written down. The equations are mooi, so what they hand about and leave
behind is mooi's data: an addition is the node `bin{op: "add", a: …, b: …}`,
an emit is `emit{values: […]}`. This module makes of that data the types in
Umgeni.Ir, and says so if it is not what it should be (which would be a
mistake in the equations or in the host, not in the Nile).

-}

import Dict exposing (Dict)
import Mooi exposing (Value(..))
import Umgeni.Ir exposing (ScalarExpr(..), Stage(..), Stmt(..))


field : String -> Dict String (Value s) -> Value s
field name has =
    Maybe.withDefault Null (Dict.get name has)


int : Value s -> Result String Int
int v =
    case v of
        Num n ->
            Ok (round n)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a whole number should be")


text : Value s -> Result String String
text v =
    case v of
        Str s ->
            Ok s

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a name should be")


listOf : (Value s -> Result String a) -> Value s -> Result String (List a)
listOf item v =
    case v of
        List values ->
            List.foldr (\x rest -> Result.map2 (::) (item x) rest) (Ok []) values

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a list should be")


expr : Value s -> Result String ScalarExpr
expr v =
    case v of
        Rec has ->
            case field "kind" has of
                Str "const" ->
                    case field "value" has of
                        Num n ->
                            Ok (Const n)

                        other ->
                            Err ("a constant is " ++ Mooi.describe other)

                Str "param" ->
                    Result.map Param (int (field "index" has))

                Str "state" ->
                    Result.map State (int (field "index" has))

                Str "input" ->
                    Result.map Input (int (field "index" has))

                Str "local" ->
                    Result.map Local (text (field "name" has))

                Str "bin" ->
                    Result.map3 Bin (text (field "op" has)) (expr (field "a" has)) (expr (field "b" has))

                Str "un" ->
                    Result.map2 Un (text (field "op" has)) (expr (field "a" has))

                Str "select" ->
                    Result.map3 Select (expr (field "cond" has)) (expr (field "then" has)) (expr (field "else" has))

                other ->
                    Err ("no scalar expression is a " ++ Mooi.describe other)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a scalar expression should be")


stmts : List (Value s) -> Result String (List Stmt)
stmts values =
    List.foldr (\x rest -> Result.map2 (::) (stmt x) rest) (Ok []) values


stmt : Value s -> Result String Stmt
stmt v =
    case v of
        Rec has ->
            case field "kind" has of
                Str "let" ->
                    Result.map2 Let (text (field "name" has)) (expr (field "expr" has))

                Str "assign" ->
                    Result.map2 Assign (text (field "name" has)) (expr (field "expr" has))

                Str "if" ->
                    Result.map3 If (expr (field "cond" has)) (listOf stmt (field "then" has)) (listOf stmt (field "else" has))

                Str "emit" ->
                    Result.map Emit (listOf expr (field "values" has))

                Str "feed" ->
                    Result.map
                        (if Mooi.truthy (field "tail" has) then
                            TailFeed

                         else
                            Feed
                        )
                        (listOf expr (field "values" has))

                Str "setState" ->
                    Result.map2 SetState (int (field "index" has)) (expr (field "expr" has))

                Str "forward" ->
                    Result.map Forward (listOf forwarded (field "stages" has))

                other ->
                    Err ("no statement is a " ++ Mooi.describe other)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a statement should be")


forwarded : Value s -> Result String (Maybe ( String, List ScalarExpr ))
forwarded v =
    case v of
        Null ->
            Ok Nothing

        Rec has ->
            Result.map2 (\name args -> Just ( name, args )) (text (field "name" has)) (listOf expr (field "args" has))

        _ ->
            Err "a stage of a mid-stream ⇒ is neither a process nor (→)"


stages : Value s -> Result String (List Stage)
stages =
    listOf stage


stage : Value s -> Result String Stage
stage v =
    case v of
        Rec has ->
            case field "kind" has of
                Str "stage" ->
                    Result.map2 Named (text (field "name" has)) (listOf (listOf expr) (field "args" has))

                Str "sortBy" ->
                    Result.map SortBy (listOf int (field "keyIndexes" has))

                Str "identity" ->
                    Ok Identity

                Str "reverse" ->
                    Ok Reverse

                Str "dupCat" ->
                    branches DupCat (field "branches" has)

                Str "dupZip" ->
                    branches DupZip (field "branches" has)

                Str "groupBy" ->
                    Result.map2 GroupBy (listOf int (field "keyIndexes" has)) (Ok (Mooi.truthy (field "stable" has)))

                Str "reduceBy" ->
                    Result.map3 ReduceBy
                        (int (field "width" has))
                        (listOf int (field "keyIndexes" has))
                        (listOf
                            (\f ->
                                case f of
                                    Rec reduced ->
                                        Result.map2 Tuple.pair (int (field "index" reduced)) (expr (field "op" reduced))

                                    _ ->
                                        Err "a reduced field is not a record"
                            )
                            (field "fields" has)
                        )

                other ->
                    Err ("no stage is a " ++ Mooi.describe other)

        _ ->
            Err ("the IR has " ++ Mooi.describe v ++ " where a stage should be")


branches : (List Stage -> List Stage -> Stage) -> Value s -> Result String Stage
branches make v =
    case v of
        List [ a, b ] ->
            Result.map2 make (stages a) (stages b)

        _ ->
            Err "a stage that duplicates its input wants two branches"

# mooi

A small language for writing down what another language means.

A mooi program is a list of equations. Each names a function, says what
shape of input it applies to, and gives the answer. The first equation that
fits is the one used. Shapes are written the way a syntax tree is built, so
`add{left, right}` fits an addition and names its two parts.

## An example

Here is a language of sums and products of x, and what it means
([examples/arithmetic.mooi](examples/arithmetic.mooi)):

```
eval num{value} d       = d.num value
eval x{} d              = d.x
eval add{left, right} d = d.add (eval left d) (eval right d)
eval mul{left, right} d = d.mul (eval left d) (eval right d)
```

These four equations do not say what a number is, or what adding does. That
is left to `d`, the reader, and who reads decides what comes out:

```
numbers x =
  { num: \n -> n
  , x:   x
  , add: \a b -> a + b
  , mul: \a b -> a * b }

slopes x =
  { num: \n -> [n, 0]
  , x:   [x, 1]
  , add: \[a, da] [b, db] -> [a + b, da + db]
  , mul: \[a, da] [b, db] -> [a * b, a * db + da * b] }
```

`eval tree (numbers 5)` is an interpreter: it gives the tree's value where x
is 5. `eval tree (slopes 5)` gives the value and how fast it is changing,
and nobody differentiated anything. The file has two more readers, one that
gives a program as text and one that gives a simpler tree. It is live, and
can be changed, on [the site's meaning page](https://techbelly.github.io/midlands/meaning.html).

This is what mooi is for. [What Nile means](../umgeni/meaning/nile.mooi) is
about two hundred lines of such equations, with a reader left open. Given numbers
they are an interpreter. Given symbols, what they leave behind is the
compiler's intermediate code, so the same equations are the compiler's front
end and the thing it is tested against.

A second small example, [examples/stack.mooi](examples/stack.mooi), compiles
the same trees to a machine with a stack, tidies the instructions and runs
them. It shows lists, and patterns that look several items into one.

## The language

### Equations

```
sign x
  | x < 0     = "negative"
  | x > 0     = "positive"
  | otherwise = "zero"

keep e@num{value} | value != 0 = [e]
keep _                         = []
```

A definition starts at the margin; lines that continue it are indented.
`--` starts a comment. Equations for one name are tried in the order
written. One that carries a condition after `|` is used only if the
condition holds, and equations that share their patterns and differ only in
their conditions can be stacked under one head, as `sign` is.

A definition with no parameters is a value, worked out once, when it is
first wanted.

### Patterns

| pattern | fits |
|---|---|
| `x` | anything, and names it |
| `_` | anything |
| `3`, `"plus"`, `true`, `false`, `null` | that value |
| `add{left, right}` | a node of kind `add`, naming two of its fields |
| `num{value: 0}` | a node of kind `num` whose value fits the pattern `0` |
| `e@num{value}` | what `num{value}` fits, naming the whole of it `e` too |
| `[]`, `[a, b]` | a list of none, of two |
| `[first, ...rest]` | a list of one or more |

There is no space between a node's name and its `{`.

### Expressions

| | |
|---|---|
| `f x y` | a function applied. Every function takes its arguments one at a time, so `f x` is a function still waiting for `y` |
| `\x y -> x + y` | a function without a name; its parameters are patterns |
| `let a = 1, [b, c] = pair in a + b + c` | names for the length of an expression; each binding is a pattern |
| `if c then a else b` | |
| `+ - * /`, `++` | arithmetic; joining two texts or two lists |
| `== != < <= > >=`, `&&`, <code>&#124;&#124;</code> | comparison; and, or (the right side is not worked out if the left settles it) |
| `x ?? d` | `x`, or `d` if `x` is missing |
| <code>x &#124;&gt; f</code> | `f x`, written in the order things happen: <code>tree &#124;&gt; compile &#124;&gt; tidy</code> |
| `a; b` | `a` for what it does, then `b` |
| `[1, 2, 3]` | a list |
| `{x: 1, y: 2}`, `{...r, y: 3}` | a record; a record like `r` but for `y` |
| `r.x` | a field (missing, if `r` has none of that name) |
| `add{left: a, right: b}` | a node: a record that knows its kind |
| `()` | nothing: what a function that wants no argument is given |

Loosest first, the operators bind in the order `;`, `|>`, `??`, `||`, `&&`,
the comparisons, `++`, `+ -`, `* /`, with a function's application tighter
than all of them. A comparison does not chain.

### Values

Numbers, texts, `true` and `false`, lists, records, functions, and one
missing value, written `null` (or `()` where it stands for "no argument").
A node is a record with a field `kind`; `add{…}` builds one and the pattern
`add{…}` fits one. Texts have no escapes.

### What a program is given

A host gives a program more functions, by name. The ones every program has:

| | |
|---|---|
| `map filter find all any foldl foldr` | over a list, with a function first |
| `mapi eachi` | the same, the function given each item and its place |
| `each` | a function done to every item, for what it does |
| `zip zipWith concat concatMap reverse` | |
| `length head at take drop sum range replicate` | |
| `member indexOf indices compact` | `compact` drops what is missing |
| `not id str` | |
| `fmt "% of %" [a, b]` | a message: each `%` is the next value |
| `fail message` | refuse the program, saying why |
| `must x message` | `x`, or that refusal if `x` is missing |
| `otherwise` | `true`, for a last condition |

A function may do something as well as answer. The compiler's host has
`emit`, which writes a statement of the program being compiled; that is why
there is a `;`.

## Using it

From Elm, where it is implemented, a program is loaded with what its host
gives it, and a definition is looked up and called. Running it wants the
host's state to start from, and gives the answer with the state after:

```elm
value : Result String (Mooi.Value ())
value =
    Mooi.load source Mooi.Prelude.prelude
        |> Result.andThen
            (\program ->
                (Mooi.global program "value" |> Mooi.andThen (\f -> Mooi.call f [ tree, Mooi.Num 5 ]))
                    { host = (), once = Dict.empty }
                    |> Result.map Tuple.first
                    |> Result.mapError Debug.toString
            )
```

([site/src/Page/Meaning.elm](../site/src/Page/Meaning.elm) does exactly this
for the site's page.) From Node, through the compiler's front door
([umgeni/umgeni.mjs](../umgeni/umgeni.mjs)):

```js
ask({ task: 'mooi', source, calls: [['value', [tree, 5]]] })   // → [{ value: 28 }]
```

A tree is plain data: `{ kind: 'add', left: …, right: … }`.

## The implementation

About 1,950 lines of Elm in [src/](src/) (`npm run sizes`):

- [Mooi/Parse.elm](src/Mooi/Parse.elm) reads the text. [Mooi/Syntax.elm](src/Mooi/Syntax.elm) is what it reads it into.
- [Mooi.elm](src/Mooi.elm) is the values and the evaluator: fitting patterns, trying equations in order, applying functions. Since a host's function may do something, evaluation carries the host's state along.
- [Mooi/Prelude.elm](src/Mooi/Prelude.elm) is the functions every program has.
- [Mooi/Json.elm](src/Mooi/Json.elm) turns values to and from JSON.

[test/](test/) holds a program that uses the whole language, with what each
call of it comes to, and runs the examples. [grammar.ohm](grammar.ohm) is the
syntax written out as a grammar, which the parser follows.

## The name

The Mooi River in KwaZulu-Natal joins the Umgeni. *mooi* is also Afrikaans
for "beautiful".

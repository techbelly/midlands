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
about 250 lines of such equations, with a reader left open. Given numbers
they are an interpreter. Given symbols, what they leave behind is the
compiler's intermediate code, so the same equations are the compiler's front
end and the thing it is tested against.

A second small example, [examples/stack.mooi](examples/stack.mooi), compiles
such trees, of numbers alone, to a machine with a stack, tidies the instructions and runs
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

### Headings

```
plus : Sum → Sum → Sum
  num{value: 0} b = b
  a num{value: 0} = a
  a b             = add{left: a, right: b}
```

A line `name : …` with indented lines under it is a heading. Each line
under it is an equation for `name`, written without the name. A line
indented further than the first belongs to the equation above it. The
heading ends at the next line that starts at the margin.

What follows the colon says what `name` takes and gives. mooi counts the
arrows: `plus` here takes two things, and equations that take more or fewer
are refused. A kind is otherwise for the reader, unless the file sets out
the ways of writing it (below, under "The language on the page"). Then
there must be an equation for each of those ways, or one that fits
anything, and mooi says which is missing: "'eval' has no equation for
⟦ a * b ⟧". A kind spelled a letter or two away from one the file sets out
(`Expresion`) is taken for a slip and refused, so that a slip cannot
quietly switch the check off.

A heading may have parameters, written before the colon:

```
scaled (by : Number) : Sum → Number
  num{value} = value * by
  x{}        = by
```

`by` is the first argument of `scaled`, and every equation under the
heading can use it without saying it. An arrow in a heading may be typed
`->`.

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
than all of them. A comparison does not chain. A `let … in` and a `\x ->`
reach as far as they can, past a `;` to the end of the expression they are
in.

### The language on the page

The patterns so far name a node by its kind, `add{left, right}`, and the
reader has to know that an `add` is what is written `a + b`. A file can
instead say how its language is written, and then write it that way:

```
m, n ∈ Number
a, b ∈ Sum

Sum ::=
  ⟦ n ⟧     = num{value: n}
  ⟦ x ⟧     = x{}
  ⟦ a + b ⟧ = add{left: a, right: b}
  ⟦ a * b ⟧ = mul{left: a, right: b}

eval : Sum → Reader → Answer
  ⟦ n ⟧ d     = d.num n
  ⟦ x ⟧ d     = d.x
  ⟦ a + b ⟧ d = d.add (eval a d) (eval b d)
  ⟦ a * b ⟧ d = d.mul (eval a d) (eval b d)
```

First the letters: `a, b ∈ Sum` says that `a` and `b` stand for a piece of
the language of the kind `Sum`. `es ∈ Sum*` would be a letter for several.
Then, under `Sum ::=`, the ways of writing a `Sum` with those letters, and
the node each one is. Between the brackets a declared letter is a place
for a piece, and everything else is itself.

A bracket is short for one node. What is between the brackets is fitted,
word for word, to the ways of writing the file has set out, and it must fit
one of them whole. mooi never parses the language: `⟦ a + b * c ⟧` fits
nothing above, and one bracket does not go inside another. Spaces and line
breaks between the brackets do not count, so a long way of writing can be
laid out over several lines. A starred letter stands for the list of what
is written in its place, however the pieces are divided there; it cannot be
written out as its items.

After that `⟦ … ⟧` can stand wherever its node could, as a pattern or as an
expression. Any letter of the right kind may fill a place, a letter with a
number after it (`a1`, `a2`) is that letter again, and a number may stand
where a `Number` goes, so `⟦ 0 ⟧` fits a zero. Which way of writing is meant
is told by the kinds: `⟦ n ⟧` and `⟦ x ⟧` differ because `n` is a letter for
a Number and `x`, in this file, is not a letter at all. (Nile's own syntax
does declare an `x`, for a name.)

[examples/notation/arithmetic.mooi](examples/notation/arithmetic.mooi) is
the first example again, written like this.
[What Nile means](../umgeni/meaning/nile.mooi) is written this way too, with
Nile's own syntax set out in [syntax.mooi](../umgeni/meaning/syntax.mooi).

### Values

Numbers, texts, `true` and `false`, lists, records, functions, and one
missing value, written `null` (or `()` where it stands for "no argument").
The missing value counts as false where a condition is wanted.
A node is a record with a field `kind`; `add{…}` builds one and the pattern
`add{…}` fits one. Texts have no escapes.

### What a program is given

A host gives a program more functions, by name. The ones every program has:

| | |
|---|---|
| `map filter find all any foldl foldr` | over a list, with a function first. `foldl f start [a, b]` is `f (f start a) b`, and `foldr f start [a, b]` is `f a (f b start)` |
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
gives it, and a definition is asked for by name:

```elm
value : Result String (Mooi.Value ())
value =
    Mooi.load source Mooi.Prelude.prelude
        |> Result.andThen
            (\program ->
                Mooi.ask program "value" [ tree, Mooi.Num 5 ]
                    |> Result.mapError Debug.toString
            )
```

([site/src/Page/Meaning.elm](../site/src/Page/Meaning.elm) does this for the
site's page. A host with state of its own, as the compiler has, uses
`Mooi.callNamed`, which carries the state along.) mooi has no `elm.json` of
its own: it is a source directory of the compiler's project,
[umgeni/elm.json](../umgeni/elm.json), so `elm make` is run from `umgeni/`.

From Node, through the compiler's front door
([umgeni/umgeni.mjs](../umgeni/umgeni.mjs)). Saved as `try.mjs` at the root
and run with `node try.mjs`:

```js
import { readFileSync } from 'node:fs';
import { ask } from './umgeni/umgeni.mjs';

const source = readFileSync('mooi/examples/arithmetic.mooi', 'utf8');
const x = { kind: 'x' };
const tree = { kind: 'add', left: { kind: 'mul', left: x, right: x }, right: { kind: 'num', value: 3 } };
console.log(ask({ task: 'mooi', source, calls: [['value', [tree, 5]]] }));   // → [ { value: 28 } ]
```

A tree is plain data. Each call is answered with `{ value }`, or with
`{ refused }` if the program said `fail`, or `{ broken }` if no equation
fitted.

## The implementation

About 3,400 lines of Elm in [src/](src/) (`npm run sizes`):

- [Mooi/Lex.elm](src/Mooi/Lex.elm) makes the text tokens. It is where a heading's equations are given their name.
- [Mooi/Notation.elm](src/Mooi/Notation.elm) reads a file's letters and its ways of writing, and puts the node in place of each `⟦ … ⟧`. The parser and the evaluator never see a bracket.
- [Mooi/Heading.elm](src/Mooi/Heading.elm) holds the equations under a heading to what the heading says: how many arguments, and an equation for each way of writing a kind.
- [Mooi/Parse.elm](src/Mooi/Parse.elm) reads the tokens. [Mooi/Syntax.elm](src/Mooi/Syntax.elm) is what it reads them into.
- [Mooi.elm](src/Mooi.elm) is the values and the evaluator: fitting patterns, trying equations in order, applying functions. Since a host's function may do something, evaluation carries the host's state along.
- [Mooi/Prelude.elm](src/Mooi/Prelude.elm) is the functions every program has.
- [Mooi/Data.elm](src/Mooi/Data.elm) makes plain data and takes it apart, for a host written in Elm.
- [Mooi/Json.elm](src/Mooi/Json.elm) turns values to and from JSON.
- [Mooi/Trial.elm](src/Mooi/Trial.elm) is a program and calls of its definitions, each answered: what the `mooi` task above runs.

[test/](test/) holds a program that uses the whole language, with what each
call of it comes to, and runs the examples. [grammar.ohm](grammar.ohm) is the
syntax written out as a grammar, which the parser follows. Headings and
`⟦ … ⟧` are not in it: both are written out in full before the parser reads.

## The name

The Mooi River in KwaZulu-Natal joins the Umgeni. *mooi* is also Afrikaans
for "beautiful".

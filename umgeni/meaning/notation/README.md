# Ways to write Nile's equations

Tried on 2026-12-03, for Ben to pick from. The question was: what should
code that describes expressions look like, and how can you glance at a mooi
file and see that it is Nile's equations?

The files in this directory are candidate A below, written out in full
beside the real equations in `umgeni/meaning/`: `nile.mooi` and
`pipelines.mooi`, and `syntax.mooi`, which says how the two of them write
Nile and is read before each. They run: `umgeni/test/notation.test.mjs` reads them in
place of the originals and gets the recorded output for every library, and
the same answers from the interpreter. Nothing uses them otherwise. B and C
are sketches and do not run.

Independent critics scored the equations as they are at 3 on the rubric's
scale, the first cut of A at 5 and the third at 6, with the equations for
expressions and statements "alone a 7". What they faulted and could be
mended has been; what is left is listed, and the questions that are yours
are in `DECISIONS.md`.

All the samples are the same eight equations: what a Nile expression means.

## Today

```
expr num{value} ρ                 = scalar (D.num value)
expr var{name} ρ                  = lookup ρ name
expr binOp{op, left, right} ρ     = apply op [expr left ρ, expr right ρ]
expr unOp{op, operand} ρ          = apply op [expr operand ρ]
expr cond{cases, otherwise: last} ρ = foldr (guard ρ) (expr last ρ) cases
expr tuple{elements} ρ            = tuple (map (\element -> expr element ρ) elements)
expr field{object, field} ρ       = part (expr object ρ) field
expr typed{expr: inner, type} ρ   = fitted (expr inner ρ) (P.type type) "cannot ascribe this value to its type"
```

You have to know that `binOp` is `a + b` and `cond` is `{ a if c, b }`. The
names come from the parser, and nothing on the page shows any Nile.

## A. The language on the page (built)

First the letters and what kind of piece each stands for, as a textbook
does. Then a grammar: under each kind, the ways of writing one with those
letters. Then the equations, written that way.

```
n          ∈ Number
x, f       ∈ Name
op         ∈ Operator
a, b, c, e ∈ Expression
es         ∈ Expression*
T          ∈ Type

Expression ::=
  ⟦ n ⟧            = num{value: n}
  ⟦ x ⟧            = var{name: x}
  ⟦ a op b ⟧       = binOp{op: op, left: a, right: b}
  ⟦ op a ⟧         = unOp{op: op, operand: a}
  ⟦ { cases, e } ⟧ = cond{cases: cases, otherwise: e}
  ⟦ ( es ) ⟧       = tuple{elements: es}
  ⟦ e . f ⟧        = field{object: e, field: f}
  ⟦ e : T ⟧        = typed{expr: e, type: T}

expr : Expression → Environment → Value
  ⟦ n ⟧ ρ            = scalar (D.num n)
  ⟦ x ⟧ ρ            = lookup ρ x
  ⟦ a op b ⟧ ρ       = apply op [expr a ρ, expr b ρ]
  ⟦ op a ⟧ ρ         = apply op [expr a ρ]
  ⟦ { cases, e } ⟧ ρ = foldr (guard ρ) (expr e ρ) cases
  ⟦ ( es ) ⟧ ρ       = tuple (map (\e -> expr e ρ) es)
  ⟦ e . f ⟧ ρ        = part (expr e ρ) f
  ⟦ e : T ⟧ ρ        = fitted (expr e ρ) (P.type T) misfit.typed
```

How it works: a line `a, b ∈ Kind` at the margin declares letters, and
under `Kind ::=` each line `⟦ … ⟧ = node` declares a notation. The letters
between a notation's brackets and the names in its node must be the same. Between the brackets a declared
letter is a place for a piece of its kind, and everything else is literal.
After that `⟦ … ⟧` can stand wherever the node could, in a pattern or in an
expression. A use may put any letter of the same kind in a place (`e1` and
`e2` are `e` again), and which notation is meant is told by the kinds:
`⟦ n ⟧` and `⟦ x ⟧` differ because `n` is a Number and `x` a Name. It is all
spelled out before the equations are read, so the evaluator knows nothing
about it. `mooi/src/Mooi/Notation.elm`, about 500 lines with its comments, with its own tests
in `mooi/test/notation.test.mjs`.

The line `expr : Expression → Environment → Value` is a heading (Ben's
suggestion, 2026-12-03). The indented lines under it are the clauses of
`expr`, written without the name, as the lines under `Expression ::=` are
the ways of writing an expression. A line indented further than the first
clause is more of the clause above it, so guards and long right-hand sides
go below their clause. The heading ends at the next line that starts at the
margin. With its clauses at the margin below it, written in full, the line
is passed over as it was before.

A heading may also have parameters, written as Nile writes a kernel's
(`UniformColor (C : Color) : Texture`), and then the clauses leave them
out:

```
stage (here : Scope) : Stage → Stream → Stages and a Stream
  ⟦ (→) ⟧ stream     = {stages: [identity{}], stream: stream}
  ⟦ S ⟧ stream       = named here S [] stream
```

`here` is the first argument of `stage`, and is in scope in every clause.
Parameters come before what the clauses take. So `exec` has `io` as a
parameter and still says `ρ` on each line, where it comes after the
statement.

mooi counts: a name takes its heading's parameters and then one thing for
each arrow, and clauses that take more or fewer are refused ("the heading
of 'expr' says it takes 2, and its clauses take 3"). The kinds themselves
are for the reader, and mooi checks nothing of them.

What I like: `syntax.mooi` is Nile's syntax on a page, grouped as a kernel,
statements, expressions and stages, and `nile.mooi` is then equations about
bracketed Nile from its first definition. That goes most of the way to the
glance question. A bracket may run over several lines, so the legend shows
a kernel, a ∀ and an `if` laid out as Nile lays them out:

```
⟦ ∀ p
      body ⟧   = forAll{pattern: p, body: body}

⟦ if c
      yes
  else
      no ⟧     = if{cond: c, then: yes, else: no}
```

Statements come out especially well:

```
exec io ⟦ x = e ⟧ ρ   = bind ρ x (share x (expr e ρ))
exec io ⟦ x' = e ⟧ ρ  = assignTo ρ (prime x) (expr e ρ)
exec io ⟦ >> es ⟧ ρ   = send D.emit io.output misfit.out es ρ
```

So do the stages of a pipeline, Nile's own included:

```
stage here ⟦ GroupBy stable ( keys ) ⟧ stream = grouped keys true stream
stage here ⟦ SortBy ( @ f ) ⟧ stream          = {stages: [sortBy{…}], stream: stream}
stage here ⟦ Reverse ⟧ stream                 = ordered here "Reverse" stream; {stages: [reverse{}], stream: stream}
stage here ⟦ S ( args ) ⟧ stream              = named here S args stream
```

The legend is held to the parser: the test takes a piece of real Nile for
every entry, parses it, and checks that the node is of the kind the legend
says, with the fields it gives outright. That caught one mistake of mine
already (a kernel's type is not always written `A >> B`). It does not check
that the words between the brackets are themselves Nile; I chose the
samples by hand.

Two things the first cut got wrong and this one does not. `⟦ x : T = e ⟧`
used to stand for an untyped `x = e` as well, because `T` fitted a missing
type; now each has its own equation. And an `if` with no `else` has its own
entry and equation, so the page no longer suggests `else` is required.

The right-hand sides changed a little too: every sentence said to the
programmer is gathered at the foot of its file (`misfit`, `mistake`), so an
equation is not interrupted by English.

Where it falls short:

- **The kinds are only names.** mooi uses them to tell places from literal
  words and one notation from another. It does not check that what ends up
  in a place is of that kind, or that `expr` has an equation for every
  Expression. The second would be worth having.
- **No nesting.** A place holds a name or a number, not another bracket. So
  `{ s if on ∧ key = last, identity }` cannot be written in one go.
  `sugar.mooi`, which builds Nile, gained so little that I took its
  candidate out: thirteen lines of legend to rewrite eleven one-line
  builders.
- **`syntax.mooi` is put in front of each file by whoever loads them.**
  The test does it by joining the texts. mooi has no way for one file to
  name another, and an error's line number would count from the top of
  `syntax.mooi`.
- **Some letters are words.** `yes`, `no`, `body`, `prologue`, `arms` are
  letters as much as `e` is, and only the list at the top of `syntax.mooi`
  tells them from `if` and `else`. A textbook would write `ss1`, `ss2`.
- **Some of Nile is only gestured at.** `⟦ >> es ⟧` stands for
  `>> e1 >> e2`; a case of `{ a if c, b }` has no notation of its own.
- **Nile's patterns collide with its expressions.** A name is written the
  same in both, so `varPat{name}` and `tuplePat{elements}` stay as nodes.
- In an equation an `if` is written on one line, `⟦ if c yes else no ⟧`,
  which reads oddly. The legend shows it as Nile lays it out.
- The node names are still there, once each, in the legend.

## A, with ρ said once too (sketch)

The headings above say the function's name once. This goes a step further
and says `ρ` once as well. It is how a textbook sets it: `E⟦ a + b ⟧ρ`.

```
expr ρ : Expression → Value
  ⟦ n ⟧            = scalar (D.num n)
  ⟦ x ⟧            = lookup ρ x
  ⟦ a op b ⟧       = apply op [expr ρ a, expr ρ b]
  ⟦ op a ⟧         = apply op [expr ρ a]
  ⟦ { cases, e } ⟧ = foldr (guard ρ) (expr ρ e) cases
  ⟦ ( es ) ⟧       = tuple (map (expr ρ) es)
  ⟦ e . f ⟧        = part (expr ρ e) f
  ⟦ e : T ⟧        = fitted (expr ρ e) (P.type T) "cannot ascribe this value to its type"
```

It needs the piece of syntax to be the last argument everywhere, which
changes the order of arguments throughout the equations. Not built.

## B. The grammar and the meaning in one place (sketch)

Here there is no legend and there are no node names. The notations *are*
Nile's grammar, and the parser is made from them.

```
Expr ρ
  n                      → scalar (D.num n)
  x                      → lookup ρ x
  a op b                 → apply op [a ρ, b ρ]
  op a                   → apply op [a ρ]
  "{" cases "," e "}"    → foldr (guard ρ) (e ρ) cases
  "(" es ")"             → tuple (map (\e -> e ρ) es)
  e "." f                → part (e ρ) f
  e ":" T                → fitted (e ρ) (P.type T) "cannot ascribe this value to its type"
```

This is what Ohm does with its semantic actions, and it is the bigger idea:
`umgeni/nile.ohm` and `nile.mooi` would be one file, the 1,100 lines of
`Nile/Parse.elm` would go, and `sugar.mooi` could build Nile by writing
Nile, since the brackets could then nest. It needs a grammar interpreter in
Elm (precedence, the offside rule, operators a program defines for itself),
which I would guess at four or five hundred lines and a few days. It also
changes what mooi is: from a language of equations to a language of
grammars with equations. Not started; it is a decision about direction.

## C. Rules with premises (sketch)

```
ρ ⊢ a ⇓ va     ρ ⊢ b ⇓ vb
──────────────────────────────
ρ ⊢ a op b ⇓ apply op [va, vb]
```

How operational semantics are usually set. I do not think it suits: the
equations are functions already, and this says the same thing in three
lines where A takes one.

## What I would do

A as it stands, for `nile.mooi` and `pipelines.mooi`, and leave `sugar.mooi`
and `values.mooi` alone. It is small, it changes nothing underneath, and the
legend at the top of the file is the thing you asked for.

The critic's view of what would take it further, in its order: declare the
places with their kinds, in a legend laid out as a grammar and shared
between the files (done in the third cut); the table form; then B. It also pointed out that B is
bigger than my sketch makes it look: there are seven functions over the same
syntax here, not one meaning per rule, and a real grammar with the offside
rule and precedence is noisier than a legend.

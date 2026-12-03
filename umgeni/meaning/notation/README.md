# Ways to write Nile's equations

Tried on 2026-12-03, for Ben to pick from. The question was: what should
code that describes expressions look like, and how can you glance at a mooi
file and see that it is Nile's equations?

The files in this directory are candidate A below, written out in full
beside the real equations in `umgeni/meaning/` (`nile.mooi` and
`pipelines.mooi`). They run: `umgeni/test/notation.test.mjs` reads them in
place of the originals and gets the recorded output for every library, and
the same answers from the interpreter. Nothing uses them otherwise. B and C
are sketches and do not run.

An independent critic scored the equations as they are at 3 on the rubric's
scale and the first cut of A at 5. What it faulted is fixed below where it
could be without changing mooi further; what is left is listed.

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

The file first says how it will write Nile, then writes it that way.

```
⟦ n ⟧            = num{value: n}
⟦ x ⟧            = var{name: x}
⟦ a op b ⟧       = binOp{op: op, left: a, right: b}
⟦ op a ⟧         = unOp{op: op, operand: a}
⟦ { cases, e } ⟧ = cond{cases: cases, otherwise: e}
⟦ ( es ) ⟧       = tuple{elements: es}
⟦ e . f ⟧        = field{object: e, field: f}
⟦ e : T ⟧        = typed{expr: e, type: T}

expr : Expression → Environment → Value
expr ⟦ n ⟧ ρ            = scalar (D.num n)
expr ⟦ x ⟧ ρ            = lookup ρ x
expr ⟦ a op b ⟧ ρ       = apply op [expr a ρ, expr b ρ]
expr ⟦ op a ⟧ ρ         = apply op [expr a ρ]
expr ⟦ { cases, e } ⟧ ρ = foldr (guard ρ) (expr e ρ) cases
expr ⟦ ( es ) ⟧ ρ       = tuple (map (\e -> expr e ρ) es)
expr ⟦ e . f ⟧ ρ        = part (expr e ρ) f
expr ⟦ e : T ⟧ ρ        = fitted (expr e ρ) (P.type T) "cannot ascribe this value to its type"
```

How it works: a line `⟦ … ⟧ = node` at the margin declares a notation. The
names the node binds are places; everything else between the brackets is
literal. After that `⟦ … ⟧` can stand wherever the node could, in a pattern
or in an expression. It is spelled out before the equations are read, so the
evaluator knows nothing about it. `mooi/src/Mooi/Notation.elm`, about 350
lines.

The line `expr : Expression → Environment → Value` is for the reader. mooi
passes over it and checks nothing.

What I like: `nile.mooi` now opens with a table of Nile's syntax, grouped
as a kernel, statements, expressions and stages, which goes most of the way
to the glance question. A bracket may run over several lines, so the legend
shows a kernel, a ∀ and an `if` laid out as Nile lays them out:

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
exec io ⟦ >> es ⟧ ρ   = each (\e -> D.emit (fitLeaves (expr e ρ) io.output misfit.out)) es; ρ
```

The legend cannot drift from the parser: the test takes a piece of real Nile
for every entry, parses it, and checks that the node is the one the legend
says.

Two things the first cut got wrong and this one does not. `⟦ x : T = e ⟧`
used to stand for an untyped `x = e` as well, because `T` fitted a missing
type; now each has its own equation. And an `if` with no `else` has its own
entry and equation, so the page no longer suggests `else` is required.

The right-hand sides changed a little too: the sentences that say what did
not fit are gathered at the foot of the file as `misfit`, so an equation is
not interrupted by English.

Where it falls short:

- **The letters matter.** `⟦ n ⟧` is a number and `⟦ x ⟧` is a name only
  because of which letter is used, as in a textbook. Write `⟦ y ⟧` and mooi
  says it could be either. A use can rename places only when one notation
  has that shape.
- **No nesting.** A place holds a name or a number, not another bracket. So
  `{ s if on ∧ key = last, identity }` cannot be written in one go.
  `sugar.mooi`, which builds Nile, gained so little that I took its
  candidate out: thirteen lines of legend to rewrite eleven one-line
  builders.
- **Places are told from literal words only by the right-hand side.**
  `yes`, `no`, `body` and `arms` are places; `if` and `else` are not; nothing
  in the type shows which. A textbook would declare its letters
  (`e, a, b ∈ Expression`), and mooi has nowhere to do that yet.
- **Each file has its own legend.** `pipelines.mooi` repeats three entries
  from `nile.mooi`, because the equation files are loaded separately.
- **Nile's patterns collide with its expressions.** A name is written the
  same in both, so `varPat{name}` and `tuplePat{elements}` stay as nodes.
- In an equation an `if` is written on one line, `⟦ if c yes else no ⟧`,
  which reads oddly. The legend shows it as Nile lays it out.
- The node names are still there, once each, in the legend.

## A, in a table (sketch)

The same, without repeating the function's name and `ρ` on every line. This
is how a textbook sets it: `E⟦ a + b ⟧ρ`.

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
changes the order of arguments throughout the equations. It would be
perhaps eighty lines more in mooi's parser. Not built.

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
between the files; the table form; then B. It also pointed out that B is
bigger than my sketch makes it look: there are seven functions over the same
syntax here, not one meaning per rule, and a real grammar with the offside
rule and precedence is noisier than a legend.

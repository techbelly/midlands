# Ways to write Nile's equations

Tried on 2026-12-03, for Ben to pick from. The question was: what should
code that describes expressions look like, and how can you glance at a mooi
file and see that it is Nile's equations?

The files in this directory are candidate A below, written out in full
beside the real equations in `umgeni/meaning/`. They run:
`umgeni/test/notation.test.mjs` reads them in place of the originals and
gets the recorded output for every library. Nothing uses them otherwise.
B and C are sketches and do not run.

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

What I like: the top of `nile.mooi` becomes a table of Nile's syntax, which
answers the glance question. Statements come out especially well:

```
exec io ⟦ x = e ⟧ ρ   = bind ρ x (share x (expr e ρ))
exec io ⟦ x' = e ⟧ ρ  = assignTo ρ (x ++ "'") (expr e ρ)
exec io ⟦ >> es ⟧ ρ   = send D.emit io.output "…" es ρ
```

Where it falls short:

- **The letters matter.** `⟦ n ⟧` is a number and `⟦ x ⟧` is a name only
  because of which letter is used, as in a textbook. Write `⟦ y ⟧` and mooi
  says it could be either. A use can rename places only when one notation
  has that shape.
- **No nesting.** A place holds a name or a number, not another bracket. So
  `{ s if on ∧ key = last, identity }` cannot be written in one go, and
  `sugar.mooi`, which builds Nile, gains little: its small builders become
  `bin op a b = ⟦ a op b ⟧`, but the bodies it assembles are still calls to
  those builders.
- **Nile's patterns collide with its expressions.** A name is written the
  same in both, so `varPat{name}` and `tuplePat{elements}` stay as nodes.
- **`⟦ if c yes else no ⟧`** is not how Nile writes an `if` (it uses
  indentation), and I could not find a one-line form that is.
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
legend at the top of the file is the thing you asked for. B is the one worth
talking about before doing anything more.

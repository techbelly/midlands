# Progress

**Mode: unattended** (Ben, 2026-12-03: "work unattended today and do a
series of passes"). Branch `elm-whole`. Nothing is pushed and no pull
request is open: see the note at the end.

**Budget:** at most 2 passes over the four code areas (3 iterations each at
most), one exploration pass on notation with prototypes of the leading
candidates, then stop and report.

## Now

**Stopped, for Ben.** Pass 1 ran two iterations on front, middle and back
and one on figures; notation had four cuts. Every area is parked: each
critic judged its area converged or nearly so, with what is left either a
question of taste (DECISIONS.md) or a short mechanical list that would
firm up its score without lifting it (kept at the end of this file). The
second pass the budget allowed was not started: the account's usage limit
stopped the run twice, and the critics did not expect another iteration
to move any area a point.

Nothing is pushed. `main` is untouched. All work is on `elm-whole`, one
commit an iteration.

## Scores

| area | baseline | now | critic's last verdict |
|---|---|---|---|
| front | 5 | 7 | After iteration 2, a bare 7: `Nile/Parse.elm` "now reads as flat pipelines over records and would pass beside `Parser/Advanced.elm`"; the encoder, the syntax tree and mooi's `match` and `eval` would pass beside `List.elm`. Not 8 because of `tryClauses` (four deep, on the hot path), `Preprocess.join`, mooi's parser applying pipelines to `tokens` in eleven places, and an untouched `Mooi/Lex.elm`. **Nearly converged.** |
| middle | 4 | 7 | After iteration 2, narrowly a 7: "every item that held it at 6 is gone", and Dual, Run, Ir/Read, Shape and most of Concrete read at the level of `Pass/Fuse.elm`. Not 8 because of `Concrete.byStreams`, a stream and its parameters fetched as a pair in five places, and argument names such as `which`. **Nearly converged; the rest is mostly Ben's taste.** |
| back | 5 | 7 | After iteration 2, a low 7: Wasm, Wasm/Binary, Pass/Derivative, CLike and Gpu/Stage "would now sit beside `Fuse.elm` unremarked". Not 8 because Gpu/Texture, Pass/Share, Gpu/Wire and Wasm/InPlace are still at 6 (InPlace has 20 module-level locals for two unrelated functions). **Nearly converged.** |
| figures | 6 | 7 | Better, thinly a 7: one button, one picture, one pixel; a record of work per machine; named slopes. **Converged: needs Ben's taste call** on `Derivative.beziers`. |
| notation | 3 | 6 | Third cut, between the anchors: in `nile.mooi` "the reader no longer holds two vocabularies"; the `expr` and `exec` blocks alone would be 7. Not 7 because `pipelines.mooi` was half converted, the legend was a list and not a grammar, and the right-hand sides are now the harder half. A fourth cut takes up what was mechanical. **What is left needs Ben** (DECISIONS.md, 1). |

No iteration was judged churn. Every iteration left the generated code of
every library as recorded. On the final merged branch the whole suite (649
tests in 37 files), the typecheck and the site build pass, and I looked at
the site's pages and a notebook page in Chrome.

Measured (`python3 tools/shape.py`):

| area | | functions | longest | over 40 lines | deepest indent | more than 5 parameters |
|---|---|---|---|---|---|---|
| front | baseline | 198 | 124 (`eval`) | 7 | 13 | 0 |
| | now | 353 | 38 (`prelude`) | 0 | 9 | 0 |
| middle | baseline | 190 | 116 (`assembleFamily`) | 12 | 16 | 4 |
| | now | 337 | 30 (`stage`, in Ir/Read) | 0 | 8 | 0 |
| back | baseline | 296 | 93 (`sort`) | 14 | 11 | 10 |
| | now | 432 | 38 (`kernel`) | 0 | 7 | 5 |
| figures | baseline | 112 | 36 (`request`) | 0 | 10 | 4 |
| | now | 140 | 32 (`view`) | 0 | 8 | 3 |

The script counts each word of a record or tuple pattern as a parameter,
so the "more than 5" that are left are all false: no function now takes
more than five. No function in the compiler or the figures is now over
40 lines; at the start 33 were, the longest 124.

The cost is length. The compiler is 15,572 lines of Elm, from 13,200 at
the start of the day: there are 1,262 functions where there were 796, each
with its type and usually a line saying what it is.

## Notation: candidate A, the language on the page

A file says which letters it uses for pieces of the language it defines,
how it writes each construct with them, and then writes it that way:

    a, b ∈ Expression
    op ∈ Operator

    ⟦ a op b ⟧ = binOp{op: op, left: a, right: b}

    expr ⟦ a op b ⟧ ρ = apply op [expr a ρ, expr b ρ]

Built as an addition to mooi (`mooi/src/Mooi/Notation.elm`, about 500 lines
with its comments; nothing that was mooi before reads differently). Written
in it, beside the originals and not in place of them:

- `mooi/examples/notation/arithmetic.mooi`
- `umgeni/meaning/notation/syntax.mooi` (Nile's syntax on a page),
  `nile.mooi` and `pipelines.mooi`. `umgeni/test/notation.test.mjs` reads
  them in place of the originals, holds them to the recorded output of
  every library and to the interpreter's answers, and holds every line of
  `syntax.mooi` to what the Nile parser really gives.

Four cuts. The first was scored 5 against a baseline of 3 and the third 6;
the fourth (the legend as a grammar, `Statement ::=` over its forms; every
letter between a notation's brackets required to be used; `pipelines.mooi`
converted throughout; messages gathered at the foot) has not been scored.
In order: the first was scored 5 against a baseline of 3. The
second took up the critic's faults in the files (a kernel, ∀ and `if` on
the page; honest equations for a declaration and an `if`). The third took
up its first suggestion for mooi: letters declared with their kinds, which
is what tells a place from a literal word and one notation from another,
and one shared legend. `umgeni/meaning/notation/README.md` sets the
candidates side by side.

Also in the prototype: a line `expr : Expression → Environment → Value` at
the margin is allowed and passed over, for the reader. From the evening of
2026-12-03, at Ben's suggestion, it is also a heading: clauses indented
under it are clauses of `expr`, written without the name, and a heading
may have parameters, written as a Nile kernel's are
(`stage (here : Scope) : Stage → …`), which the clauses then leave out. The candidate files and the arithmetic example use
it. Not scored by a critic.

## Log

- 2026-12-03: rubric drafted (unratified). Baseline critic: front 5,
  middle 4, back 5, figures 6.
- Notation candidate A built and running; committed as an addition.
- Pass 1 iteration 1 started: four workers.
- Notation critic: before 3, candidate A 5. Its faults taken up in a second
  cut; `sugar.mooi`'s candidate dropped as churn, as the critic judged it.
- Pass 1 iteration 1 done. The four branches conflicted in three places
  (Concrete, Js, the shape script), resolved by hand. Critics: front 5→6,
  middle 4→6, back 5→6, figures 6→7.
- Between iterations, what two areas had each written for themselves was
  joined: a refusal is one type (`Ir.Refusal`), signatures and record
  layouts are encoded once (`Ir.Wire`), "do to each item something that can
  fail" has one word and home (`Results.traverse`, `Results.fold`), the
  helpers for mooi's data live beside mooi (`Mooi.Data`), and calling a
  definition by name is `Mooi.callNamed`. `umgeni/README.md` lists the new
  modules.
- Left as they are, on purpose: `isLetter` is written in both parsers (each
  language says what its own letters are), and the Nile parser and mooi's
  notation module each keep a five-line helper of their own, so that neither
  language's front end imports the compiler.
- Notation, third cut: letters with kinds (`a, b ∈ Expression`) and a shared
  `syntax.mooi`; mooi's own tests for notations added.
- Pass 1 iteration 2 started: workers on front, middle and back.
- Notation critic on the third cut: 6. Fourth cut made from its mechanical
  items. Checking the legend against the parser found that a kernel's type
  is not always written `A >> B`. Notation is now parked for Ben.
- Middle, iteration 2: 6→7. The whole suite (649 tests in 37 files) and the
  typecheck pass with it merged. The critic read `Dual.elm`, `Run.elm` and
  `Ir/Read.elm` line by line and found no change in behaviour.
- Back, iteration 2: 6→7. The whole suite and the typecheck pass with it
  merged; the worker hashed 180 further outputs (nine libraries under
  twenty sets of options) and found them the same before and after. The
  compiler is now 15,328 lines of Elm.
- From the back critic, done by me: the WebAssembly writer says again why
  a tail feed's token is always in locals; `wholeStage` in the JavaScript
  writer is `writtenStage`, as "whole" already means a whole-stream stage
  there.
- Front, iteration 2: 6→7. It conflicted with middle's in one function
  (`Declared.operator`), resolved by hand. The worker compared the old and
  new compilers on 16,444 requests, 7,260 of them errors, and none was
  answered differently.
- From the front critic, done by me: the Nile parser's header no longer
  claims every rule has the grammar's name; `opensEither` is
  `opensPatternOrAtom`; `matchAll` says what happens to values left over.
- Seen across areas, not done: `Pass/Derivative.elm` (back) writes the rules
  for dual numbers a second time, over expressions, where `Dual.elm`
  (middle) writes them over numbers behind a `Base` that only numbers use.
- Noticed, not touched: `npm test` reports two obsolete snapshots in
  `runtime/gpu/gpu.test.ts`, left from an older name of a `describe`.

## Left over: mechanical, not taste

What the last critics listed that needs no decision, for whoever takes the
next iteration. None of it changes behaviour.

- **front**: mooi's parser applies a pipeline to `tokens` in eleven places
  (`mooi/src/Mooi/Parse.elm`: a token rule and `oneOf` would make them
  pipelines), and `listPattern` reads again the comma lists `listOf` reads;
  `Preprocess.join` is 36 lines doing three jobs; `Mooi/Lex.elm` still has
  `c`, `n`, `x`; in `Nile/Parse.elm`, `withOutfix` nests an `if` in a
  lambda in an `if`, and `outStmt` and `inStmt` are one rule written twice.
- **middle**: `Concrete.byStreams` applies a state action inside a
  `Result.map3`; a process's stream and its parameters are fetched as a
  pair in five places in `Elaborate.elm` and `Elaborate/Process.elm` (one
  `Declared` function returning both would remove `kernelsWanted` and
  `stagesOf`); `Ir.ReduceBy` still carries `List ( Int, ScalarExpr )`.
- **back**: `Gpu/Texture.elm`'s `kernel` (35 lines, letters for names) has
  not had the pass `Gpu/Stage.elm` got; `Gpu/Lower.elm`'s `Threads` would
  be plainer with two binding fields than one field placed by two tests;
  `Pass/Share.elm` threads its naming by hand through three tuples;
  `Wasm/Binary.forRange` takes five positional arguments.
- **figures**: `flat`, `each`, `both`, `addedUp` in `Derivative.elm` are
  zero, map, map2 and sum under vague names; the A/B/C `case` is written
  three times beside `Curve.point`; `Streams.tokens` is 30 lines.

## Note on pushing

The improvement-loop skill says to open a draft pull request and push after
every iteration. I have not. Nothing from this branch has been pushed so
far, the repository is public, and the branch carries a draft of the site's
words that Ben has said he wants to rewrite before people see them. Pushing
is his to say. One commit per iteration is kept locally in the skill's
format, and `git push -u origin elm-whole && gh pr create --draft` would
publish it all.

# Progress

**Mode: unattended** (Ben, 2026-12-03: "work unattended today and do a
series of passes"). Branch `elm-whole`. Nothing is pushed and no pull
request is open: see the note at the end.

**Budget:** at most 2 passes over the four code areas (3 iterations each at
most), one exploration pass on notation with prototypes of the leading
candidates, then stop and report.

## Now

Pass 1, iteration 2. Workers on front, middle and back, each from the
critic's list of what still holds its score down. Figures is parked: the
critic judged it converged at 7, with two questions for Ben (DECISIONS.md,
3). Notation waits for the front worker to finish with mooi's parser.

## Scores

| area | baseline | after pass 1 iter 1 | critic's verdict |
|---|---|---|---|
| front | 5 | 6 | Better: every baseline finding gone. Not 7 because the Nile parser's rule bodies and `Nile/Encode.elm` are untouched (`process` is a 182-column lambda over nested tuples), and mooi's `match` is 45 lines. Not converged. |
| middle | 4 | 6 | Better: the pyramids, the six-parameter `lower`, `mi`/`ni`/`rx` and the tuples-with-comments are gone. Not 7 because `Dual.elm` and `Run.elm` are untouched (a 100-line function) and readers of mooi's data are written three times. Not converged. |
| back | 5 | 6 | Better: no pyramid and no function with six positional parameters. Uneven: Js, Share, Compile and Main near 7; Wasm, InPlace, Derivative and CLike not (`admit` four deep, tuples in Wasm, single-letter names). Not converged. |
| figures | 6 | 7 | Better, thinly a 7: one button, one picture, one pixel; a record of work per machine; named slopes. **Converged: needs Ben's taste call** on `Derivative.beziers`. |
| notation | 3 | 5 | Candidate A's first cut: "a stranger sees `⟦ >> es ⟧`, `⟦ x' = e ⟧` in a column and knows each line is about a construct"; not 7 because the kernel and ∀ were not on the page, two vocabularies remained, and the legend's rule for places was false. A second cut takes those up and has not been scored. |

No area's iteration was judged churn. Every iteration left the generated
code of every library as recorded; the whole suite (622 tests), the
typecheck and the site build pass on the merged result, and I looked at
the pages in Chrome.

Measured (`python3 tools/shape.py`):

| area | | functions | longest | over 40 lines | deepest indent | more than 5 parameters |
|---|---|---|---|---|---|---|
| front | baseline | 198 | 124 (`eval`) | 7 | 13 | 0 |
| | now | 284 | 47 (`eval`) | 2 | 9 | 1 |
| middle | baseline | 190 | 116 (`assembleFamily`) | 12 | 16 | 4 |
| | now | 286 | 100 (`arithmetic`, in Dual) | 2 | 10 | 0 |
| back | baseline | 296 | 93 (`sort`) | 14 | 11 | 10 |
| | now | 382 | 54 (`reduce`) | 4 | 8 | 5 |
| figures | baseline | 112 | 36 (`request`) | 0 | 10 | 4 |
| | now | 140 | 32 (`view`) | 0 | 8 | 3 |

The script counts each word of a record or tuple pattern as a parameter,
so the "more than 5" that are left are all false: no function now takes
more than five. The compiler is 14,466 lines of Elm, from 13,200: the
functions are smaller and there are half as many again, each with its
type and often a line saying what it is.

## Notation: candidate A, the language on the page

A file says how it will write the language it defines, and then writes it
that way:

    ⟦ a op b ⟧ = binOp{op: op, left: a, right: b}

    expr ⟦ a op b ⟧ ρ = apply op [expr a ρ, expr b ρ]

Built as an addition to mooi (`mooi/src/Mooi/Notation.elm`, 350 lines;
nothing that was mooi before reads differently). Two files are written in
it, beside the originals and not in place of them:

- `mooi/examples/notation/arithmetic.mooi`
- `umgeni/meaning/notation/nile.mooi`, which `umgeni/test/notation.test.mjs`
  reads in place of nile.mooi and holds to the recorded output of every
  library.

Also in the prototype: a line `expr : Expression → Environment → Value` at
the margin is allowed and passed over, for the reader.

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
- Noticed, not touched: `npm test` reports two obsolete snapshots in
  `runtime/gpu/gpu.test.ts`, left from an older name of a `describe`.

## Note on pushing

The improvement-loop skill says to open a draft pull request and push after
every iteration. I have not. Nothing from this branch has been pushed so
far, the repository is public, and the branch carries a draft of the site's
words that Ben has said he wants to rewrite before people see them. Pushing
is his to say. One commit per iteration is kept locally in the skill's
format, and `git push -u origin elm-whole && gh pr create --draft` would
publish it all.

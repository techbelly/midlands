# Progress

**Mode: unattended** (Ben, 2026-12-03: "work unattended today and do a
series of passes"). Branch `elm-whole`. Nothing is pushed and no pull
request is open: see the note at the end.

**Budget:** at most 2 passes over the four code areas (3 iterations each at
most), one exploration pass on notation with prototypes of the leading
candidates, then stop and report.

## Now

Pass 1, iteration 1. A worker for each code area (front, middle, back,
figures), each in a worktree of its own, working from the baseline critic's
findings for that area. On notation, a first candidate is built and runs.

## Scores

| area | baseline | now | critic's last verdict |
|---|---|---|---|
| front | 5 | 5 | Most functions short and named; held down by `scanOps` and `logicalLines` nesting six deep, mooi's 124-line `eval`, helpers written twice, comments carrying what a type should. |
| middle | 4 | 4 | Elaborate and Substitute sit at 3 (116-line `assembleFamily`, a counter threaded by hand, names like `mi` and `rx`); Ir, Run, Dual and the Ir readers are near 6. |
| back | 5 | 5 | A low 5: seven functions take six to eight positional parameters, three `andThen` pyramids, helpers written two to four times within the area. |
| figures | 6 | 6 | No function over 36 lines and the asked-for layout everywhere; held down by a button written three times, a picture four times, `askAll` nesting five deep. |
| notation | 3 | 5 | Candidate A's first cut: "a stranger sees `⟦ >> es ⟧`, `⟦ x' = e ⟧` in a column and knows each line is about a construct"; not 7 because the kernel and ∀ were not on the page, two vocabularies remained, and the legend's rule for places was false. Second cut (kernel, ∀ and `if` in the legend; honest decl and if; legend checked against the parser) awaits the critic. |

Measured (`python3 tools/shape.py`), at baseline:

| area | functions | longest | over 40 lines | deepest indent | more than 5 parameters |
|---|---|---|---|---|---|
| front | 198 | 124 (`eval`) | 7 | 13 | 0 |
| middle | 190 | 116 (`assembleFamily`) | 12 | 16 | 4 |
| back | 296 | 93 (`sort`) | 14 | 11 | 10 (7 by the critic's count; the script counts a record pattern as several) |
| figures | 112 | 36 (`request`) | 0 | 10 | 4 |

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

## Note on pushing

The improvement-loop skill says to open a draft pull request and push after
every iteration. I have not. Nothing from this branch has been pushed so
far, the repository is public, and the branch carries a draft of the site's
words that Ben has said he wants to rewrite before people see them. Pushing
is his to say. One commit per iteration is kept locally in the skill's
format, and `git push -u origin elm-whole && gh pr create --draft` would
publish it all.

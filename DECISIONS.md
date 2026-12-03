# Decisions for Ben

Taste calls met during the unattended run of 2026-12-03, in priority order.
Each has what was prepared so that the decision is a pick.

## 1. How should Nile's equations be written?

`umgeni/meaning/notation/README.md` shows the same eight equations four
ways. In short:

- **Today**: `expr binOp{op, left, right} ρ = …`
- **A, built and running**: the file says how it writes Nile
  (`⟦ a op b ⟧ = binOp{…}`), then `expr ⟦ a op b ⟧ ρ = …`. The candidate
  files are in `umgeni/meaning/notation/`, beside the real ones, and a test
  holds them to the recorded output.
- **A in a table**: the same without repeating `expr … ρ` on each line.
  Sketch only.
- **B**: the grammar and the meaning in one file, the parser made from it.
  Sketch only; a few days' work and a change of direction.

**To adopt A**: copy the three files from `umgeni/meaning/notation/` over
`umgeni/meaning/`, delete the directory and its test. Nothing else changes.
**To drop it**: delete the directory, the test, `mooi/examples/notation/`
and `mooi/src/Mooi/Notation.elm`, and take the `Quote` token out of
`Mooi/Lex.elm`.

My recommendation: adopt A for `nile.mooi` and `pipelines.mooi`. Talk about
B before doing more.

## 2. Should mooi have signature lines?

The prototype lets a file say `expr : Expression → Environment → Value`
above a definition. mooi passes over the line and checks nothing. It helps
a reader, and it can lie. Options: keep as is; check at least that the
number of arrows matches the definition; drop it.

My recommendation: keep, and check the count.

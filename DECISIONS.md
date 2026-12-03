# Decisions for Ben

Taste calls met during the unattended run of 2026-12-03, in priority order.
Each has what was prepared so that the decision is a pick.

## 1. How should Nile's equations be written?

`umgeni/meaning/notation/README.md` shows the same eight equations four
ways. In short:

- **Today**: `expr binOp{op, left, right} ρ = …`
- **A, built and running**: a file says which letters it uses for pieces
  of Nile (`a, b, e ∈ Expression`) and how it writes each construct
  (`⟦ a op b ⟧ = binOp{…}`), then `expr ⟦ a op b ⟧ ρ = …`. The candidate
  files are in `umgeni/meaning/notation/`, beside the real ones:
  `syntax.mooi` is Nile's syntax on one page, and `nile.mooi` and
  `pipelines.mooi` are the equations. A test holds them to the recorded
  output of every library and holds `syntax.mooi` to the real parser.
- **A under headings** (Ben's suggestion, built the same evening): a line
  `expr : Expression → Environment → Value` with the clauses indented under
  it, written without `expr`. The candidate files now use it. **Ben,
  2026-12-03: "I like these changes - they feel Nile-ish, fewer tokens same
  meaning."** That settles the heading form. Later: he finds `plus` and
  `times` "very readable" as tables, so they stay, and takes a mis-indented
  clause as the usual price of significant whitespace. He has not yet said
  whether the candidate files replace the real ones.
- **B**: the grammar and the meaning in one file, the parser made from it.
  Sketch only; a few days' work and a change of direction.

**To adopt A**: copy `nile.mooi` and `pipelines.mooi` from
`umgeni/meaning/notation/` over those in `umgeni/meaning/`, move
`syntax.mooi` beside them, and have the compiler read `syntax.mooi` before
each of the two (a line in `Umgeni/Meaning.elm` and one more text in the
request, where the test now joins the texts itself). Then delete the
directory and fold its test into the others.
**To drop it**: delete the directory, its test, `mooi/examples/notation/`,
`mooi/test/notation.test.mjs` and `mooi/src/Mooi/Notation.elm`, and take
the `Quote` token and `∈` out of `Mooi/Lex.elm`.

My recommendation: adopt A for `nile.mooi` and `pipelines.mooi`. Talk about
B before doing more.

If A, the second critic left five smaller questions, all of them yours:

1. **Letters or words for places?** `⟦ if c yes else no ⟧` now, or
   `⟦ if c ss1 else ss2 ⟧` so that a place looks like a letter. I lean to
   words: `prologue` and `epilogue` say more than `ss1` and `ss2`.
2. **Say ρ once too?** The function's name is now said once, in a heading,
   and so is a parameter of the heading, written as a Nile kernel's is:
   `exec (io : Streams) : Statement → Environment → Environment`. The
   clauses of `exec` and `expr` still each say `ρ`, which comes after the
   piece of syntax. Making ρ a parameter means `expr ρ e` for `expr e ρ`
   throughout. The host calls `expr` itself, expression first
   (`Umgeni/Staged.elm`), and the same host reads the real equations, so
   that cannot be done in the candidate files alone: it goes with adopting
   them, or the real `nile.mooi` changes its order at the same time.
3. **Which end first?** `nile.mooi` starts with the kernel and its state
   and reaches expressions at line 150. A textbook starts with expressions.
   The critic would put expressions and statements first, or move the state
   machinery to a file of its own. I lean to a file of its own.
4. **Nile's signs on the right?** The equations say `&&`, `!=`, `not` and
   `\e ->` beside Nile's `∧`, `≠`, `¬`, `∀`. mooi could take the signs. I
   have no strong view.
5. **Should mooi check coverage?** With the grammar it could say "`expr`
   has no equation for `⟦ e : T ⟧`". Cheap now, and it would make the
   kinds mean something. I lean yes.

## 2. Should mooi have signature lines?

The prototype lets a file say `expr : Expression → Environment → Value`
above a definition, and since the evening of 2026-12-03 the line can be a
heading with the definition's clauses indented under it, and can name the
definition's first arguments as parameters (`stage (here : Scope) : …`).
Apart from that mooi
checks nothing of what follows the colon. It helps a reader, and it can lie.
Options: keep as is; check at least that the number of arrows matches the
definition; drop the types and keep a bare heading.

My recommendation: keep, and check the count. **Ben, 2026-12-03: "I like
the idea of a count check." Built: a name takes its heading's parameters
and one thing for each arrow, and clauses that differ are refused.**

## 3. The derivative page: a trick, or a table?

`site/src/Page/Derivative.elm` has to make the tokens that carry "one along
a direction". It used to be a 6×6 table of 0s and 1s. The worker replaced
the table with `Curve.beziers (oneAlong direction)`: the same function that
makes a curve's tokens, given a curve that is 1 in one coordinate and 0 in
the others. That works because every number in a token is a sum of
coordinates. It is shorter, and the critic called it "linearity used as a
trick": it needs its comment, and it would be silently wrong if
`Curve.beziers` ever added a constant.

Options: keep it, with the comment; go back to a table, with names for the
rows; keep it and add a test that `Curve.beziers` of the zero curve is all
zeros (which is what the trick relies on).

My recommendation: keep it and add the test. The critic judged the figures
area converged at 7 apart from this.

A smaller one on the same page: `Slopes` has the same fields as `Curve`
(`a`, `b`, `c`, each a point). Should it be its own type, or openly "a
curve of numbers"? I would leave it its own type.

## 4. May the WebAssembly bytes change?

The rule for today was that no pass changes any generated code, and
`tools/corpus.json` holds the bytes. The hand-written sort in
`umgeni/src/Umgeni/Wasm/InPlace.elm` reuses two locals for different
things in different places (`borrowed`, `alsoBorrowed`), which is the
least clear thing left in the back end. Giving each piece its own locals
would read plainly and would change the bytes (not what they compute).

Options: leave it; allow it, check the WebAssembly against JavaScript and
the interpreter as the tests already do, and record the new hashes.

My recommendation: allow it, as one commit of its own that changes nothing
else. I have not done it.

## 5. Small names

Words I or a worker chose that the critics remarked on. Each is a rename
and nothing more.

- **`traverse`** for "do to every item something that can fail, and give
  all the results or the first failure". It was `all`, `each` and
  `traverse` in different modules; it is now `traverse` everywhere
  (`Results.traverse`, `Mooi.traverse`, `Lowering.traverse`). It is the
  word elm-community uses, and it is jargon. `each` is the plain word, but
  mooi already uses `each` for "do it and keep nothing".
- **`Standing`** (in `Wasm.elm`, where a statement stands: its slot, the
  ifs around it). The critic found it the oddest and offered
  `Surroundings`.
- **`Texts`** (a request's Nile sources and equations): weak, left.
- **`Invoke` / `PassOn`** (what a `⇒` stage does): kept; `Invoke` is the
  one place the code does not say "call".

## 6. A little speed, or a little plainness?

In mooi's evaluator two tidy forms made the slowest test nearly a fifth
slower (46 s to 54 s), so the worker kept the faster forms with a comment
each: `isKind` written out instead of `kindOf fields == Just name`, and a
record written out in `apply` instead of `{ function | given = … }`. They
are in `mooi/src/Mooi.elm`.

My recommendation: leave them as they are.

## 7. The middle of the compiler: names, and one duplication

The critic put the middle area at 7 after two iterations and said the rest
is mostly yours.

- **A function that already has the noun.** `Run.stage` runs a stage, so
  its argument cannot also be `stage`; the worker called it `which`. The
  alternative is verbs for the functions (`runStage stage`,
  `encodeProcess process`). I lean to verbs.
- **`Data.string` beside `Data.text`** in `mooi/src/Mooi/Data.elm`: the
  first reads a string or gives nothing, the second gives any value as
  text. Easy to mix up. I would rename the second `shown`.
- **`whereMoving`** in `Dual.elm` (apply a rule only where a derivative is
  not zero). The critic offers `unlessZero`. I agree.
- **Two types called `Outcome`**, one in `Concrete` and one in `Elaborate`.
- **Dual numbers are written twice.** `Dual.elm` has the rules over numbers,
  behind a `Base` so that they could run over anything; only numbers use
  it. `Pass/Derivative.elm` has the same rules again over expressions.
  Either the pass uses `Dual.arithmetic` with expressions as its base, and
  there is one copy of the rules, or `Dual` drops `Base` and is plainly
  about numbers. The first is the better story (one set of rules, read two
  ways, which is the project's whole idea) and is a day's careful work
  because the generated code must not change. Not started.
- **How wide is a line?** About fifty lines in the area run from 111 to 126
  columns. Is 120 fine, or do you want 100?

## 8. The back of the compiler

The critic put the back area at a low 7 after two iterations: nearly
converged, one more short iteration would even it out (Gpu/Texture,
Pass/Share and Gpu/Wire have not had the attention Wasm and Gpu/Stage
did). Its questions for you:

- **Should the IR's `Stmt` be `Statement`?** Then `stmt`, the one name in
  the back end that is not a whole word, can go. It touches most modules.
  I lean yes, as one mechanical commit.
- **Letters in the calculus.** `a b da db x v d` in `Pass/Derivative.elm`
  match the formulas in its comments; `ka kb kc` in `Pass/Share.elm` do
  not match anything. I would keep the first and spell out the second.
- **Should the JavaScript writer refuse what the WGSL writer refuses?**
  For an expression that is meant to read only parameters, WGSL returns an
  error if it reads state or input; JavaScript now writes nothing there,
  which would be a syntax error in the output. Elaboration never makes such
  IR, so this is about what a mistake in the compiler looks like. I lean
  to refusing in both.
- **One module of hand-written WebAssembly, or two?**
  `Wasm/InPlace.elm` holds a sort and a reduction that share nothing but
  twenty named locals. Splitting it into `Wasm/Sort.elm` and
  `Wasm/Reduce.elm` changes no bytes. I lean to splitting. (Question 4
  above, whether the bytes may change, is what would let the sort itself
  read plainly.)

## 9. The two parsers

The critic put the front area at a bare 7 after two iterations. Its
questions for you:

- **The grammar's names.** The Nile parser's rules are named as
  `umgeni/nile.ohm` names them (`ident`, `opSeq`, `aType`, `stmt`), so the
  two files can be read side by side. They are not whole words. Six rules
  depart from the grammar's names already. Keep the correspondence, or
  spell everything out? I lean to keeping it, and renaming the grammar's
  own rules to whole words in both files at once.
- **`tryClauses`** in `mooi/src/Mooi.elm` nests four deep. It is the
  hottest function in the compiler and the worker found every flatter form
  slower. Accept it, or flatten at a measured cost?
- **Recursive rules.** Six of the Nile parser's rules are still written as
  functions of the text and the place, because Elm will not let values
  refer to each other in a ring. elm/parser solves the same thing with
  `lazy`. I would leave it: there is a note saying why.
- **`isLetter`** is written in both parsers, comment and all. One copy
  means Nile's parser importing mooi's lexer. I left two.

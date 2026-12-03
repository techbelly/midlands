# Rubric

**Status: drafted by Claude on 2026-12-03 for an unattended run. Not yet
ratified by Ben.** Work proceeds against it conservatively until he amends
or approves it.

## Goal

The Elm reads so that someone who knows Elm, and has not met this project,
can follow any function without leaning on its comments. A mooi file that
defines Nile can be seen at a glance to be a definition of Nile.

## Areas

| | what it covers |
|---|---|
| **front** | `umgeni/src/Nile/`, `mooi/src/`: the two parsers, mooi's evaluator and prelude |
| **middle** | `umgeni/src/Umgeni/` Elaborate, Meaning, Staged, Substitute, Shape, Ir, Ir/, Concrete, Dual, Run |
| **back** | `umgeni/src/Umgeni/` Pass/, Js, CLike, Scalar, Wasm, Wasm/, Gpu/, Compile; `umgeni/src/Main.elm` |
| **figures** | `site/src/Figure/`, `site/src/Page/` |
| **notation** | mooi's syntax, as it shows in `umgeni/meaning/*.mooi` and `mooi/examples/` |

## Reference anchors

For the four code areas:

- `elm/core`'s own source, `List.elm` and `Dict.elm`: short functions,
  names that carry the meaning, comments only for what the code cannot say.
- `elm/parser`'s `Parser/Advanced.elm`: a combinator library whose pipeline
  style keeps sequencing flat.
- rtfeldman's `elm-spa-example`: an application's modules, each with its
  types first and its wire formats at the edge.
- In this repository, `umgeni/src/Umgeni/Pass/Fuse.elm`, and `Main.elm` in
  the layout Ben asked for on 2026-11-28 (entry point, types, logic, decode
  and encode last, no JSON in the logic).

For notation:

- A denotational semantics as a textbook sets it: Winskel, *The Formal
  Semantics of Programming Languages*, chapter 5, with the construct in
  semantic brackets on the left and its meaning on the right.
- Ohm's semantic actions (the arithmetic example at ohmjs.org): meaning
  attached to the grammar's own rules.
- Nile itself (`gezira/rasterize.nl`): compact, mathematical, its own
  signs.

## Scale for the code areas (front, middle, back, figures)

- **1** A transliteration. Long functions, tuples for everything, names
  like `c`, `mi`, `rx`, comments that narrate each line.
- **3** Works and has headers, but is generic inside: many functions over
  40 lines, nesting four or more deep, state threaded by hand through
  tuples, comments needed to follow the control flow, helpers written more
  than once.
- **5** Competent. Most functions are short and named for what they do. A
  few hard spots remain (a pyramid of `andThen`, six positional
  parameters). Comments mostly say why and sometimes say what. Little is
  duplicated within the area.
- **7** Would pass unremarked beside the anchors. Any function can be
  followed without its comment. Data is in named records and types, not
  positional tuples. No pyramid deeper than two. No helper written twice.
  Comments are for why, and for the domain.
- **9** Someone would point at it as how to write this in Elm. The module
  reads top down as its header says, and the types tell the story.

## Scale for notation

- **1** A functional program. Nothing on the page says which language is
  being defined.
- **3** Equations by pattern over the syntax tree's node names
  (`binOp{op, left, right}`). A reader must know those names to see which
  Nile construct a line is about. (Where it stands.)
- **5** Each equation is visibly about a construct, and who reads the
  equations is plain, but the reader still holds two vocabularies.
- **7** Would sit unremarked beside the anchors: the Nile construct appears
  on the left in Nile's own syntax, and its meaning on the right.
- **9** Someone would single it out. The file reads as the definition of
  Nile from top to bottom, and it still runs.

## Hard criteria (checked every iteration)

- `elm make` succeeds for `umgeni/src/Main.elm` and every page.
- The generated code of every library is what `tools/corpus.json` records
  (`npx vitest run tools`). No iteration changes behaviour.
- `npm test` passes whole; `npm run typecheck` is clean.
- For notation: whatever is proposed still runs the existing equations to
  the same IR, and the old syntax can be converted mechanically.
- Measured each iteration, per area (a script counts them): the longest
  function in lines, the deepest indentation, and how many functions take
  more than five parameters. These should fall, and are reported, but are
  not targets to be gamed.

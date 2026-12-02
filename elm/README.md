# umgeni in Elm

The front half of the compiler, written again in [Elm](https://elm-lang.org):
Mooi, the Nile parser, and elaboration from syntax tree to IR. It reads the
same equations the TypeScript compiler reads
([umgeni/src/semantics/*.mooi](../umgeni/src/semantics)), as text, and is
held to the TypeScript by tests: the same programs through both, the same
answers.

| | |
|---|---|
| [src/Mooi.elm](src/Mooi.elm), [Mooi/](src/Mooi) | Mooi: its values, its parser, the evaluator and the prelude. A function can do something as well as answer (a host's `emit` records a statement), so evaluation carries the host's state along |
| [src/Nile/](src/Nile) | Nile source to its syntax tree: the layout made plain ([Preprocess](src/Nile/Preprocess.elm)), the grammar of `nile.ohm` read rule by rule ([Parse](src/Nile/Parse.elm)), the tree's types ([Ast](src/Nile/Ast.elm)) and the tree as the plain data the equations read ([Encode](src/Nile/Encode.elm)) |
| [src/Umgeni/](src/Umgeni) | Elaboration: shapes, the IR, the symbolic domain Nile's meaning is run on ([Staged](src/Umgeni/Staged.elm)), a mid-stream `⇒` compiled away ([Substitute](src/Umgeni/Substitute.elm)) and the elaborator itself ([Elaborate](src/Umgeni/Elaborate.elm)). And the IR run as it stands, a statement at a time ([Run](src/Umgeni/Run.elm)): slow, and enough to see a library work |
| [src/Main.elm](src/Main.elm), [umgeni.mjs](umgeni.mjs) | The compiler as a program a host asks things of, by port; and Node's way of asking. Main reads the request and writes the answer, no more |
| [src/Mooi/Trial.elm](src/Mooi/Trial.elm) | Mooi asked by itself, for the tests: a program, calls of its definitions, and a small host with a counter |
| [src/Curve.elm](src/Curve.elm), [curve.mjs](curve.mjs) | A page: one curve, filled by gezira's rasterizer, compiled and run in the browser by the Elm alone |

What it does not do yet: the passes (fusion, folding, sharing, the
derivative), and the back ends. Its IR is interpreted, not compiled.

## One curve

    node elm/curve.mjs && open elm/build/curve.html

A quadratic Bézier and the line back to its start, with three points to
drag. The page is given gezira's `types.nl` and `rasterize.nl` and the
equations as text; it parses and elaborates them when it opens, and runs
`Rasterize` over the two Béziers each time a point moves. Each square is a
span, as dark as its coverage. Under the picture, the area the spans cover
beside the area the curve's formula gives.

## Held to the TypeScript

[test/](test) runs with the rest (`npm test`) wherever `elm` is installed,
and is skipped where it is not:

- Mooi: one program exercising the whole language and prelude, 47 calls,
  the same answers or the same complaints.
- The parser: every library the demos compile gives the same syntax tree.
- Elaboration: every library gives the same IR (up to 104 processes and
  1.6 MB of it), the same templates, and the same refusals for the same
  reasons.
- Running: three rasterizers over the same curves give the spans the
  TypeScript back end's code gives, to the last digit.

`elm make src/Main.elm --output=build/umgeni.js` builds it by hand.

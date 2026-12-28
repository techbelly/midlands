# umgeni

A compiler for Nile, written in [Elm](https://elm-lang.org). From Nile
source it writes JavaScript, WebAssembly, and WGSL passes for a GPU.

What Nile *means* is not in the Elm. It is in [meaning/](meaning/), as about
580 lines of equations in [mooi](../mooi/), and the compiler reads them. The
equations leave open what a number is and what it is to emit one. Read with
symbols, what they leave behind is the compiler's intermediate code. Read with
numbers, they are an interpreter, and the compiler is tested against it. ([The
site's meaning page](https://techbelly.github.io/midlands/meaning.html) shows
the idea on four equations.)

This is Nile with a few extensions: a running sum, a window of two
neighbours, and grouping are *declared* in the source instead of written
out as state kept by hand, so that a parallel back end can see what it is
allowed to do. [roda/](../roda/) uses them.

## The way through

```
Nile source
   │   src/Nile/
   ▼
syntax tree
   │   src/Umgeni/Elaborate.elm, reading meaning/*.mooi with symbols
   ▼
IR: kernels of scalar statements, pipelines of kernels
   │   src/Umgeni/Pass/
   ▼
   ├─ src/Umgeni/Js.elm       JavaScript
   ├─ src/Umgeni/Wasm.elm     WebAssembly
   └─ src/Umgeni/Gpu/         WGSL
```

[src/Umgeni/Compile.elm](src/Umgeni/Compile.elm) is the whole of it in a
screen, and the place to start reading. Then, in order:

**Nile to a syntax tree** ([src/Nile/](src/Nile/))

- [Preprocess](src/Nile/Preprocess.elm) makes the layout plain: lines joined
  inside brackets, comments gone, indentation turned into marks.
- [Parse](src/Nile/Parse.elm) follows the grammar rule by rule; the grammar
  is written out in [nile.ohm](nile.ohm). A program's own operators have to
  be known before its expressions can be read, so their definitions' first
  lines are found first.
- [Ast](src/Nile/Ast.elm) is the tree. [Encode](src/Nile/Encode.elm) turns
  it into the plain data the equations read, and
  [Decode](src/Nile/Decode.elm) reads a type back from them.

**What Nile means** ([meaning/](meaning/), in mooi)

- [syntax.mooi](meaning/syntax.mooi): Nile's syntax on a page, as the
  equations write it. A piece of Nile between `⟦` and `⟧` stands for a node
  of the syntax tree, and this file says which. It is read before the three
  files that write Nile this way: `nile.mooi`, `sugar.mooi` and
  `pipelines.mooi`.
- [values.mooi](meaning/values.mooi): a value is a tree with scalars at its
  leaves, so `+` on two Points is `+` on each coordinate.
- [nile.mooi](meaning/nile.mooi): a kernel, its state, what one token does,
  statements, expressions.
- [sugar.mooi](meaning/sugar.mooi): the extensions, rewritten into plain
  Nile.
- [pipelines.mooi](meaning/pipelines.mooi): what `A → B → C` means, and when
  a stage may follow another.
- [streams.mooi](meaning/streams.mooi): what a process does to a whole
  stream, and so what a `⇒` in the middle of one means. Only the interpreter
  reads this one.

**Syntax tree to IR** ([src/Umgeni/](src/Umgeni/))

- [Meaning](src/Umgeni/Meaning.elm): the equations loaded, with what any
  reader of them must supply (the *domain*: eleven things, such as "make a
  number", "add", "emit").
- [Staged](src/Umgeni/Staged.elm): the domain answered with symbols. Running
  the equations over a kernel leaves its IR.
- [Elaborate](src/Umgeni/Elaborate.elm): a whole program, put together
  from three parts. [Declared](src/Umgeni/Elaborate/Declared.elm) is its
  types and signatures; [Host](src/Umgeni/Elaborate/Host.elm) is what the
  equations are given to ask about the program;
  [Process](src/Umgeni/Elaborate/Process.elm) compiles each process by its
  kind: a kernel, a pipeline, a template (a process that takes processes),
  or a family.
- [Substitute](src/Umgeni/Substitute.elm): a family is a process with a `⇒`
  in the middle, which *becomes* another pipeline part way through its
  input. It is compiled away into two ordinary kernels; its header shows
  one, before and after. [Lowering](src/Umgeni/Substitute/Lowering.elm) is
  the bookkeeping it does that with.
- [Shape](src/Umgeni/Shape.elm): a type's skeleton, and how wide it is in a
  token.
- [Ir](src/Umgeni/Ir.elm): the IR's types and the walks over it.
  [Ir/Read](src/Umgeni/Ir/Read.elm) makes it of what the equations leave;
  [Ir/Wire](src/Umgeni/Ir/Wire.elm) writes it as JSON.
- [Results](src/Umgeni/Results.elm) and [Lists](src/Umgeni/Lists.elm): the
  few things many modules want of a list, such as doing to each item
  something that can fail.

**The passes** ([src/Umgeni/Pass/](src/Umgeni/Pass/)), a module each, in
the order they run:

- [Derivative](src/Umgeni/Pass/Derivative.elm), only if asked: the library
  rewritten as its own derivative, every token carrying how it changes.
- [Fuse](src/Umgeni/Pass/Fuse.elm): a pipeline's kernels gathered into runs
  that hand tokens straight to one another. A `DupZip` of two rows of maps
  (kernels that give one token for each they take, and keep nothing) is such
  a run too: the token is copied, and each row works on its own copy.
- [Fold](src/Umgeni/Pass/Fold.elm), [Share](src/Umgeni/Pass/Share.elm),
  [Prune](src/Umgeni/Pass/Prune.elm): constants worked out, what is worked
  out twice named once, what nothing reads dropped.
- [Tail](src/Umgeni/Pass/Tail.elm): a `<<` that is the last thing its token
  does is marked, and becomes a loop.

**IR to code**

- [Js](src/Umgeni/Js.elm) writes JavaScript meant to be read; its header
  has an example. [ByKey](src/Umgeni/ByKey.elm) finds the stretches of a
  pipeline that work group by group (a `GroupBy`, kernels that keep
  nothing or keep it by the key, a `ReduceBy`), which Js writes with a
  table by key and no sort. [CLike](src/Umgeni/CLike.elm) is expressions as text,
  and [CLike/Statements](src/Umgeni/CLike/Statements.elm) statements, both
  shared with WGSL. [Scalar](src/Umgeni/Scalar.elm) is the one table of
  operators.
- [Wasm](src/Umgeni/Wasm.elm) writes a whole pipeline as one WebAssembly
  module, byte by byte, with [Wasm/Binary](src/Umgeni/Wasm/Binary.elm),
  [Wasm/Expression](src/Umgeni/Wasm/Expression.elm), and three functions
  written by hand: [Wasm/Sort](src/Umgeni/Wasm/Sort.elm),
  [Wasm/Reverse](src/Umgeni/Wasm/Reverse.elm) and
  [Wasm/Reduce](src/Umgeni/Wasm/Reduce.elm).
- [Gpu/Lower](src/Umgeni/Gpu/Lower.elm) turns a pipeline into compute
  passes, if the Nile says its sums may be done in any order, and refuses it
  with the reason if not. [Gpu/Stage](src/Umgeni/Gpu/Stage.elm) writes a
  pass's kernels as WGSL functions, with [Gpu/Wgsl](src/Umgeni/Gpu/Wgsl.elm)
  for the statements; [Gpu/Sink](src/Umgeni/Gpu/Sink.elm) is where a
  pipeline's last `>>` goes, which the host chooses; and
  [Gpu/Wire](src/Umgeni/Gpu/Wire.elm) is a plan as JSON for the runtime.
  [Gpu/Texture](src/Umgeni/Gpu/Texture.elm) writes a process from a point
  to a colour as a WGSL function.

**Running without compiling**

- [Concrete](src/Umgeni/Concrete.elm): the equations read with numbers. The
  interpreter, and what the compiler is held to.
  [Dual](src/Umgeni/Dual.elm) is the rules for numbers that carry
  derivatives, written once over whatever a number is made of.
  [Dual/Numbers](src/Umgeni/Dual/Numbers.elm) makes them of numbers, for
  the same reading; the derivative pass makes them of expressions.
- [Run](src/Umgeni/Run.elm): the IR done a statement at a time. Slow, and
  enough for a page to show a curve.

## Asking it

[src/Main.elm](src/Main.elm) is the compiler as a program that is asked
things: a request in, an answer out, both plain data.

| task | given | answers |
|---|---|---|
| `compile` | Nile sources, the equations, options | the generated JavaScript, the IR, what was refused and why |
| `lower` | those, and pipelines by name with a grid's extent and a sink | for each, a plan of WGSL passes, or why not |
| `textures` | those, and processes by name | for each, a WGSL function, or why not |
| `interpret` | those, and runs: a process, its parameters, a stream | for each, the stream it makes |
| `kernels` | sources and equations | each kernel's name and widths |
| `run` | sources, equations, a process, parameters, a stream | the IR run as it stands |
| `parse`, `elaborate` | sources (and equations) | the syntax trees; the IR before any pass |
| `mooi` | a mooi program and calls of its definitions | what each call comes to |

A request names its task and carries the rest by field. The equations go
as five texts, one for each file in [meaning/](meaning/):

```js
import { readFileSync } from 'node:fs';
import { ask } from './umgeni/umgeni.mjs';   // from the root

const text = (path) => readFileSync(path, 'utf8');
const mooi = Object.fromEntries(['syntax', 'values', 'nile', 'sugar', 'pipelines'].map((name) => [name, text(`umgeni/meaning/${name}.mooi`)]));
const sources = ['gezira/types.nl', 'gezira/rasterize.nl'].map(text);
ask({ task: 'compile', sources, mooi, options: {} }).source;   // the JavaScript
```

[src/Main.elm](src/Main.elm) decodes each request, and is where the other
tasks' fields are set out. [umgeni.mjs](umgeni.mjs) is how Node asks (`ask(request)`), and
[../runtime/compile.ts](../runtime/compile.ts) makes of the answer a library
a host can call. A page written in Elm calls the modules directly, as the
[site's figures](../site/src/Page/) do.

```sh
cd umgeni && elm make src/Main.elm --output=build/umgeni.js    # by hand; `ask` does this on first use
```

## How it is tested

[test/](test/), run by `npm test` from the root:

- **Against recordings of the original.** gezira's stroker and paints,
  compiled, give the tokens recorded from Amelang's compiler and 2012 C
  runtime (`stroke-oracle`, `paint-oracle`; to record again,
  `sh umgeni/tools/oracle/build.sh`, which fetches nile and gezira at pinned
  commits, then `npx tsx umgeni/tools/oracle/gen-stroke-fixtures.ts` and
  `npx tsx umgeni/tools/oracle/gen-paint-fixtures.ts`). An earlier
  compiler's answers on a file of kernels are held to as well
  (`differential`); that compiler is not in this repository, so its
  recording cannot be made again from here.
- **Interpreter against compiler.** Every kernel of every library, on random
  streams, agrees to the last bit (`semantics`); so do the interpreter on
  dual numbers and the derivative pass (`derivative-pass`), and JavaScript
  and WebAssembly (`wasm`, `scalar`).
- **Against what was recorded.** The generated JavaScript, WebAssembly and
  WGSL of every library hash to [../tools/corpus.json](../tools/corpus.json)
  (`npm run corpus`), which is how the Elm was first shown to write what the
  TypeScript compiler before it wrote.
- **By what is refused.** The parser, elaboration, the derivative and the
  GPU lowering each say what they will not take, in words the tests hold
  them to.
- **On a real GPU.** `npm run check:lowering` and its neighbours in
  `package.json` run under Deno and compare the GPU with the CPU; `npm run
  record:gpu` stores the GPU's answers, which `npm test` then holds the CPU
  to where there is no GPU.

## What is rough

- The parser names the line of a mistake, not the column.
- The GPU lowering takes only pipelines that group and reduce by `+`; most
  of gezira is refused. WebAssembly leaves kernels with a prologue, and
  `DupCat` and any `DupZip` that is not of maps, to JavaScript.
- A grid on the GPU gives every cell, summed into or not, and takes a key's
  whole part as its cell; the CPU gives the groups that have a token, by the
  key's value. A pipeline that is to mean the same on both keys by pixel and
  follows its sum with a kernel that drops what nothing was added to.
- `Substitute` is still the hardest reading here, with the WebAssembly
  writer and its hand-written sort next.

*Umgeni* is the river that runs through the KwaZulu-Natal Midlands to
Durban.

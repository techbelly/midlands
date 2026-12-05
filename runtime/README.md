# runtime

What a compiled Nile library runs on, and the door a host asks the compiler
through. It is TypeScript, and the only part of midlands that is, besides
the notebook's pages.

- [compile.ts](compile.ts): `compileLibrary(sources, options)` asks the
  compiler ([../umgeni/](../umgeni/)) for the generated code and makes of it
  a library a host can call. The library can also lower its own pipelines
  for the GPU (`library.lower`, `library.texture`).
- [cpu/](cpu/): the streaming runtime the generated JavaScript calls as
  `rt`. [op.ts](cpu/op.ts) is the protocol (push a token, end, say where
  output goes) and how stages join. [stages.ts](cpu/stages.ts) is the stages
  that need a whole stream: sorts, groups, reductions, reverse, the two
  that duplicate, and `byKey`, which gives each key a cell for a stretch
  the compiler wrote without its sort. [memo.ts](cpu/memo.ts) keeps work between runs.
  [wasm-instance.ts](cpu/wasm-instance.ts) drives a WebAssembly module.
  [api.ts](cpu/api.ts) is the library as a host sees it, and
  [runtime.ts](cpu/runtime.ts) is all of these under one name.
- [gpu/](gpu/): running a plan the compiler lowered. [plan.ts](gpu/plan.ts)
  is a plan's shape; [execute.ts](gpu/execute.ts) makes its buffers and
  dispatches its passes; [present.ts](gpu/present.ts) draws many paths to a
  canvas in one submission; [readback.ts](gpu/readback.ts) reads a result
  back; [device.ts](gpu/device.ts) asks the browser for a GPU.
- [ir.ts](ir.ts): the compiler's intermediate code as a host is given it, as
  types.
- [equations/](equations/): the equations that say what Nile means, as
  texts for `compile.ts` to hand the compiler, in Node and in a bundle for
  a browser.

## Using a compiled library

Each process is a function taking its parameters by the names its Nile
signature gives them, checked for presence and size; `.run(tokens)` streams
tokens through and returns what it emits:

```ts
const nile = compileLibrary(sources).api;
const spans = nile.SvgFill({ V: view, R: svg.matrix, min: [0, 0], max: [W, H] }).run(cubics);
```

Tokens are flat arrays of numbers, and every named record type comes with
its layout, so a host reads and builds tokens by field name too:

```ts
const { PathCubic, PaintedPixel } = nile.types;
PathCubic.get(t, 'n');              // a field
const X = PaintedPixel.at('P.x');   // an offset, for hot loops
```

A process run over the same array again keeps what it can. Its output is a
function of the array and its parameters and nothing else, so the runtime
remembers, for each array, what each sort, group or reverse left and what
the whole run produced, and a later run with other parameters starts at the
last of those whose earlier stages read none of the parameters that changed
([cpu/memo.ts](cpu/memo.ts)). The one thing asked of the host is not to
change an array, or its tokens, after running it.

A process can also be the host's to define. Nile has no memory to read, so
sampling an image, say, is declared in Nile by its signature alone and
defined by the host; a pipeline uses it like any stage:

```
ReadImage :: (img : Real) : Point >> Color
```

```ts
nile.provide('ReadImage', (P) => readImageOp(images[P[0]]));
```

On the GPU, a pipeline that the compiler will lower becomes a plan, and a
presenter runs it:

```ts
const plan = library.lower('RasterizePixels', [height, width], 'coverage');
const presenter = createPresenter(device, plan, { format });
presenter.frame(paths, context.getCurrentTexture().createView());
```

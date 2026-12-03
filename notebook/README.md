# notebook

The older pages: longer, with more words, each written as the work was
done. The [site](../site/) is the short way in, and builds these under
`notebook/`. They draw with Nile compiled by umgeni, on hosts written in
TypeScript. `npm run demo:serve` from the root builds `dist/` and serves it
by itself; `npm run demo:build` just builds.

- **text** (`index.html`): text set through gezira's rasterizer. Glyph
  outlines come from TrueType fonts ([src/text/ttf.ts](src/text/ttf.ts) reads
  them; Source Serif 4 is bundled) and colour emoji (Twemoji Mozilla). Word
  wrapping is written in Nile ([roda/text.nl](../roda/text.nl)). The page can run
  the same Nile three ways: on the CPU compiled to JavaScript, on the CPU
  compiled to WebAssembly, or on the GPU (reading the result back, or drawing
  it straight to the canvas).
- **tiger**: the Ghostscript tiger. Every path is filled and stroked by
  gezira's own kernels; [roda/vector.nl](../roda/vector.nl) connects them and
  [nl/svg.nl](nl/svg.nl) interprets the SVG path commands. JavaScript,
  WebAssembly or GPU, the same Nile each way. A menu swaps the tiger for
  one of three drawn with fewer cubics (2,197 as drawn; 1,959, 1,774 and
  1,517), which [tools/simplify-tiger.ts](tools/simplify-tiger.ts) made by
  the rasterizer's derivative: an anchor is taken away and the points about
  it refitted to the path's own picture
  ([src/simplify/simplify.ts](src/simplify/simplify.ts)), counting a pixel
  only for as much of it as shows through the paths painted afterwards.
- **strokes**: gezira's stroker (caps, joins, mid-stream `⇒`), drawn
  interactively on the CPU.
- **paint**: gezira's textures, gradients, compositing and filters. The
  compiler runs in the browser here, so a scene's Nile can be edited and
  recompiled; the paint is lowered to a GPU shader where it can be.
- **samples** (`samples.html`): Cairo's nineteen samples, each one's C beside
  the same picture drawn by Nile, with the Nile that drew it. Paths are built
  in TypeScript ([src/samples/path.ts](src/samples/path.ts), with text as a
  path from the font); fill, stroke, clip, paint and the transforms are
  Nile ([src/samples/draw.ts](src/samples/draw.ts)), nearly all of it
  [roda](../roda/): the even-odd rule, dashes, clipping to a shape, image
  painting through `ReadImage` (a process the host supplies; the image is
  the tiger, drawn by the same Nile), and a twentieth card, a mesh gradient,
  exact but slow (a 200-pixel patch takes over a second on the CPU). What
  is the samples' own is [nl/samples.nl](nl/samples.nl): Cairo's two
  gradients. The
  renderer menu moves the rasterizing to the GPU for the cards the presenter
  can draw (fills and strokes, under either rule, through `RasterizePixels`
  and `RasterizePixelsEvenOdd` lowered in the browser); the others say why
  they stay on the CPU. `npm run check:samples` runs the samples' own
  pipelines that lower (the even-odd rule, the clip join, the mesh) on a real
  GPU against the CPU.
- **derivative**: a circle looks for a letter. The page compiles its Nile
  ([nl/derivative.nl-lib](nl/derivative.nl-lib), the rasterizers) a second
  time in the browser as its own derivative (umgeni's
  [Pass/Derivative.elm](../umgeni/src/Umgeni/Pass/Derivative.elm)), in two
  directions for each of a closed curve's 32 control points, so every pixel
  of the curve's picture comes back with how it changes as each point
  moves. [src/derivative/fit.ts](src/derivative/fit.ts) follows that
  downhill towards a glyph's picture. Two shapes go side by side, one led by
  roda's exact rasterizer and one by gezira's, whose slope is that of the
  steps its snap to the grid makes; three small panels show the edge
  samples, their running sum and the derivative itself. The tiger, text and
  strokes pages offer the exact rasterizer too, as a checkbox.
- **hinting**: a paragraph of small text finds the pixel grid. The same
  rasterizers ([nl/hinting.nl-lib](nl/hinting.nl-lib), with nothing of the
  page's own) compiled as their own derivative, this time with a direction
  for each knot of a warp of each axis of a line, a knot to a pixel line.
  A line has hundreds of knots and a letter lies among twenty or so, so
  each letter is rasterized by itself with those and the pictures added.
  [src/hinting/hint.ts](src/hinting/hint.ts) slides the knots to bring down
  the picture's grey (the sum of c (1 − c)), holding the blurred picture and
  the spacing; stems and baselines come to rest on pixel lines without
  anything saying what they are. Two sliders let go of what holds the
  letters, and the page shows what then becomes of them.

The pages other than samples are fragments in [pages/](pages/): a title, a
one-line lede, the renderer switcher, the demo, how to use it, its static
stats, any extra pipeline panels, and the long description, each in a
`<section slot="…">`. [tools/shell.mjs](tools/shell.mjs) assembles them in
one fixed order with the shared nav, styles and footer, so the pages read
the same way and cannot drift: title, switcher, demo, the live performance
line (`#perf`), how to use, the live counts (`#stats`) and the size line,
the Nile pipeline (`#nile`), description.

A page imports a Nile library as `import { nile } from './nl/vector.nl-lib'`.
The `.nl-lib` file lists the `.nl` sources (gezira's, roda's, and the page's
own in `nl/`), and the bundler plugin
([tools/nile-plugin.ts](tools/nile-plugin.ts)) compiles them at build time, so
the pages ship generated JavaScript (`nile`), the same library compiled to
WebAssembly (`nileWasm`) and the compiled pipelines' intermediate form for
the GPU, not the compiler. The paint page is the exception.

`tools/` also holds the benchmarks and the Deno scripts that check the GPU
against the CPU (`check-tiger-gpu.ts`, `check-paint-gpu.ts`, `check-present.ts`,
`check-lowering.ts`, `check-samples-gpu.ts`).

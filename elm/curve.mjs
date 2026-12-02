// One curve, filled by gezira's rasterizer, with the compiling and the
// running both done in Elm (src/Curve.elm). This builds the page:
//
//   node elm/curve.mjs && open elm/build/curve.html
//
// Elm cannot read files, so the page hands it gezira's types and rasterizer
// and the equations that say what Nile means, as text.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = new URL('.', import.meta.url);
const read = (path) => readFileSync(new URL(path, here), 'utf8');

execFileSync('elm', ['make', 'src/Curve.elm', '--optimize', '--output=build/curve.js'], { cwd: fileURLToPath(here), stdio: 'inherit' });

const flags = {
  sources: ['../gezira/types.nl', '../gezira/rasterize.nl'].map(read),
  mooi: Object.fromEntries(['values', 'nile', 'sugar', 'pipelines'].map((name) => [name, read(`../umgeni/src/semantics/${name}.mooi`)])),
};

// Nile is full of `<`, which a page must not meet inside a script.
const asScript = (value) => JSON.stringify(value).replace(/</g, '\\u003c');

writeFileSync(new URL('build/curve.html', here), `<!doctype html>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>One curve</title>
<style>
  body { margin: 2rem; font: 15px/1.5 system-ui, sans-serif; color: #1c1c1c; background: #fbfaf7; }
  h1 { font-size: 1.25rem; font-weight: 600; margin: 0 0 0.25rem; }
  p { margin: 0 0 1.5rem; max-width: 60ch; color: #555; }
  main { display: flex; flex-wrap: wrap; gap: 2rem; align-items: flex-start; }
  figure { margin: 0; }
  figcaption { margin-top: 0.75rem; max-width: 576px; font-variant-numeric: tabular-nums; }
  svg { display: block; background: #fff; user-select: none; }
  .covered { fill: #1c1c1c; }
  .grid { fill: none; stroke: #d9d6cf; stroke-width: 0.03; }
  .outline { fill: none; stroke: #d2452d; stroke-width: 0.08; }
  .controls { fill: none; stroke: #d2452d; stroke-width: 0.05; stroke-dasharray: 0.2 0.2; }
  .handle { cursor: grab; }
  .handle circle { fill: #fff; stroke: #d2452d; stroke-width: 0.1; }
  .handle text { font: 600 0.8px system-ui, sans-serif; fill: #d2452d; }
  pre { margin: 0; font: 12.5px/1.45 ui-monospace, Menlo, monospace; color: #333; overflow-x: auto; }
  .error { color: #a4161a; }
</style>
<h1>One curve</h1>
<p>A quadratic Bézier and the line back to its start, filled by gezira's rasterizer. The Nile on the right is compiled and run on this page, in Elm. Drag A, B or C.</p>
<div id="curve"></div>
<script src="curve.js"></script>
<script>Elm.Curve.init({ node: document.getElementById('curve'), flags: ${asScript(flags)} });</script>
`);

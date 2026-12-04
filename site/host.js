// What a figure cannot do for itself, being Elm: run the code it has just
// generated. A figure that wants that has two ports. It asks through
// `toHost` and is answered through `fromHost`, each answer carrying the id
// of what was asked:
//
//   { ask: 'run', id, source, process, params, input, repeats }
//       source is JavaScript the compiler wrote (with WebAssembly inside,
//       if it was asked for). The process is run over the input tokens.
//       → { id, output, ms }        ms is the time of one run
//
//   { ask: 'gpu', id, plan, params, input }
//       plan is a pipeline lowered for the GPU with the coverage sink.
//       → { id, coverage, ms }      coverage is the plan's grid, row by row
//
//   { ask: 'paint', id, source, key, paints }
//       one layer of a picture. Each paint is a stream taken through
//       processes by name, the last of which gives pixels with their
//       colours: { parts, each, then }, every part through the `each`
//       stages by itself, then all of them together through the `then`
//       stages. A stage is { process, params }. The pixels are kept here
//       under the key, and a <nile-layer paint="key"> shows them.
//       → { id, box, counts, ms }   box is [x, y, width, height] in pixels;
//                                   counts is, for each paint, how many
//                                   tokens there were before the first
//                                   stage and after each
//
//   { ask: 'stream', id, source, paint, stages, limit }
//       the tokens a paint's stream holds after so many of its stages, or
//       the first of them, up to the limit
//       → { id, tokens }
//
//   { ask: 'glyphs', id, font, text }
//       the outlines of a text's letters, from the font file at that address
//       → { id, ascent, glyphs }    each glyph is { advance, beziers }, in ems
//
//   → { id, error } when it cannot be done, saying why.
import * as rt from '../runtime/cpu/runtime.js';
import { requestDevice } from '../runtime/gpu/device.js';
import { createCoverageReadback } from '../runtime/gpu/readback.js';
import { parseTrueType } from '../notebook/src/text/ttf.js';

// A library for each source seen: made once, since making one compiles
// its WebAssembly.
const libraries = new Map();
function library(source) {
  if (!libraries.has(source)) libraries.set(source, rt.api(new Function('rt', `return (${source})(rt);`)(rt)));
  return libraries.get(source);
}

function run({ source, process, params, input, repeats = 1 }) {
  const nile = library(source);
  let output = [];
  const started = performance.now();
  // A fresh copy of the input each time: the runtime keeps a run's output
  // for the same array, and that is not what is being timed.
  for (let i = 0; i < repeats; i++) output = nile[process](params).run(input.map((token) => [...token]));
  return { output, ms: (performance.now() - started) / repeats };
}

// One device, asked for once; and for each plan seen, its buffers.
let device;
const readbacks = new Map();
async function gpu({ plan, params, input }) {
  device ??= requestDevice();
  const ready = await device;
  if (!ready) throw new Error('this browser has no WebGPU');
  const key = JSON.stringify(plan);
  if (!readbacks.has(key)) readbacks.set(key, createCoverageReadback(ready, plan, params));
  const started = performance.now();
  const coverage = await readbacks.get(key).render(new Float32Array(input.flat()), input.length);
  return { coverage: Array.from(coverage), ms: performance.now() - started };
}

// A paint's stream, stage by stage, as far as asked. Its parts go through
// the `each` stages one by one (a stroke's subpaths: the stroker caps a
// path where its stream ends) and are joined for the `then` stages.
function flow(nile, { parts, each, then }, stages = each.length + then.length) {
  const through = (tokens, stage) => nile[stage.process](stage.params).run(tokens);
  const counts = [parts.reduce((sum, part) => sum + part.length, 0)];
  let streams = parts;
  for (const stage of each.slice(0, stages)) {
    streams = streams.map((tokens) => through(tokens, stage));
    counts.push(streams.reduce((sum, tokens) => sum + tokens.length, 0));
  }
  let tokens = streams.flat();
  for (const stage of then.slice(0, Math.max(0, stages - each.length))) {
    tokens = through(tokens, stage);
    counts.push(tokens.length);
  }
  return { tokens, counts };
}

// The layers painted, each under its key: an image, and where it goes.
const painted = new Map();

// A layer's pixels come as tokens: a colour (alpha first, premultiplied),
// then x, y and coverage. They are laid over one another in the order they
// come, in a box that just holds them.
function paint({ source, key, paints }) {
  const started = performance.now();
  const nile = library(source);
  const flows = paints.map((one) => flow(nile, one));
  let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
  for (const { tokens } of flows) {
    for (const token of tokens) {
      const x = Math.floor(token[4]), y = Math.floor(token[5]);
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
    }
  }
  if (left > right) {
    painted.delete(key);
    return { box: [0, 0, 0, 0], counts: flows.map((one) => one.counts), ms: performance.now() - started };
  }
  const width = right - left + 1, height = bottom - top + 1;
  const light = new Float32Array(width * height * 4); // red, green, blue, alpha: premultiplied
  for (const { tokens } of flows) {
    for (const [a, r, g, b, x, y, c] of tokens) {
      const i = ((Math.floor(y) - top) * width + Math.floor(x) - left) * 4;
      const keep = 1 - a * c;
      light[i] = r * c + light[i] * keep;
      light[i + 1] = g * c + light[i + 1] * keep;
      light[i + 2] = b * c + light[i + 2] * keep;
      light[i + 3] = a * c + light[i + 3] * keep;
    }
  }
  const image = new ImageData(width, height); // a canvas wants colours not premultiplied
  for (let i = 0; i < light.length; i += 4) {
    const alpha = light[i + 3];
    if (alpha <= 0) continue;
    image.data[i] = (255 * light[i]) / alpha;
    image.data[i + 1] = (255 * light[i + 1]) / alpha;
    image.data[i + 2] = (255 * light[i + 2]) / alpha;
    image.data[i + 3] = 255 * alpha;
  }
  painted.set(key, image);
  for (const layer of document.querySelectorAll(`nile-layer[paint="${key}"]`)) layer.show();
  return { box: [left, top, width, height], counts: flows.map((one) => one.counts), ms: performance.now() - started };
}

// Paints are done one to a turn, so that the browser can show each layer
// as it is finished.
let turn = Promise.resolve();
const inTurn = (work) => (turn = turn.then(() => new Promise((next) => setTimeout(next, 0))).then(work, work));

// <nile-layer paint="key">: a canvas holding the layer painted under that key.
if (typeof customElements !== 'undefined' && !customElements.get('nile-layer')) {
  customElements.define('nile-layer', class extends HTMLElement {
    static observedAttributes = ['paint'];
    connectedCallback() { this.show(); }
    attributeChangedCallback() { this.show(); }
    show() {
      const image = painted.get(this.getAttribute('paint'));
      if (!image || !this.isConnected) return;
      const canvas = this.querySelector('canvas') ?? this.appendChild(document.createElement('canvas'));
      canvas.width = image.width;
      canvas.height = image.height;
      canvas.getContext('2d').putImageData(image, 0, 0);
    }
  });
}

// A font file read once; then a text's letters, each with its outline.
const fonts = new Map();
async function glyphs({ font, text }) {
  if (!fonts.has(font)) fonts.set(font, fetch(font).then((response) => {
    if (!response.ok) throw new Error(`${font}: ${response.status}`);
    return response.arrayBuffer();
  }).then(parseTrueType));
  const read = await fonts.get(font);
  return { ascent: read.ascent, glyphs: [...text].map((letter) => { const { advance, beziers } = read.glyphFor(letter); return { advance, beziers }; }) };
}

async function answer(request) {
  switch (request.ask) {
    case 'run': return run(request);
    case 'gpu': return gpu(request);
    case 'paint': return inTurn(() => paint(request));
    case 'stream': return { tokens: flow(library(request.source), request.paint, request.stages).tokens.slice(0, request.limit) };
    case 'glyphs': return glyphs(request);
    default: throw new Error(`nothing here answers '${request.ask}'`);
  }
}

// Answer whatever this figure asks, if it has the ports to ask with.
export function attach(app) {
  if (!app.ports?.toHost || !app.ports?.fromHost) return;
  app.ports.toHost.subscribe(async (request) => {
    let said;
    try {
      said = await answer(request);
    } catch (why) {
      said = { error: String(why?.message ?? why) };
    }
    app.ports.fromHost.send({ id: request.id, ...said });
  });
}

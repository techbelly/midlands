// Answers what an Elm figure asks through its ports: run generated code, read a font, paint a canvas.
import * as rt from '../runtime/cpu/runtime.js';
import { requestDevice } from '../runtime/gpu/device.js';
import { createCoverageReadback } from '../runtime/gpu/readback.js';
import { parseTrueType } from '../notebook/src/text/ttf.js';
import { flow, mixed, mixing, takeFrontFirst } from './flow.js';

const libraries = new Map();
function library(source) {
  if (!libraries.has(source)) libraries.set(source, rt.api(new Function('rt', `return (${source})(rt);`)(rt)));
  return libraries.get(source);
}

function run({ source, process, params, input, repeats = 1 }) {
  const nile = library(source);
  let output = [];
  const started = performance.now();
  for (let i = 0; i < repeats; i++) output = nile[process](params).run(input.map((token) => [...token]));
  return { output, ms: (performance.now() - started) / repeats };
}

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

const painted = new Map();

// One layer painted and shown under its key; with `into`, its pixels go to a whole picture as well.
function paint({ source, key, paints, mix, into }) {
  const nile = library(source);
  const started = performance.now();
  const flows = paints.map((one) => flow(nile, one));
  const box = show(key, mixed(nile, flows, mix));
  const whole = into ? intoPicture(nile, into, flows, mix) : null;
  return { box, counts: flows.map((one) => one.counts), ms: performance.now() - started, ...(whole ? { whole } : {}) };
}

// Keeps pixels under a key as an image for a <nile-layer> to show; gives the box that just holds them.
function show(key, mixedPixels) {
  const pixels = mixedPixels.filter((pixel) => pixel[2] > 0);
  if (pixels.length === 0) {
    painted.delete(key);
    return [0, 0, 0, 0];
  }
  let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
  for (const [x, y] of pixels) {
    if (x < left) left = x;
    if (x > right) right = x;
    if (y < top) top = y;
    if (y > bottom) bottom = y;
  }
  [left, top, right, bottom] = [left, top, right, bottom].map(Math.floor);
  const width = right - left + 1, height = bottom - top + 1;
  const image = new ImageData(width, height);
  for (const [x, y, alpha, red, green, blue] of pixels) {
    const i = ((Math.floor(y) - top) * width + Math.floor(x) - left) * 4;
    image.data[i] = (255 * red) / alpha;
    image.data[i + 1] = (255 * green) / alpha;
    image.data[i + 2] = (255 * blue) / alpha;
    image.data[i + 3] = 255 * alpha;
  }
  painted.set(key, image);
  for (const layer of document.querySelectorAll(`nile-layer[paint="${key}"]`)) layer.show();
  return [left, top, width, height];
}

const pictures = new Map();
// Mixes a layer into a whole picture; layers must come front first, and the last gives { box, pixels }.
function intoPicture(nile, { key, round, last }, flows, mix) {
  let picture = pictures.get(key);
  if (!picture || picture.round !== round) pictures.set(key, (picture = { round, mixing: mixing(nile, mix) }));
  takeFrontFirst(picture.mixing, flows);
  if (!last) return null;
  pictures.delete(key);
  const pixels = picture.mixing.end();
  return { box: show(key, pixels), pixels: pixels.length };
}

let turn = Promise.resolve();
const inTurn = (work) => (turn = turn.then(() => new Promise((next) => setTimeout(next, 0))).then(work, work));
const lastAsked = new Map();
// One paint to a turn; a layer asked for again before its turn is painted once, as last asked for.
function paintInTurn(request) {
  lastAsked.set(request.key, request.id);
  return inTurn(() => {
    if (lastAsked.get(request.key) !== request.id) throw new Error('asked for again since');
    return paint(request);
  });
}

// <nile-layer paint="key">: a canvas holding the layer painted under that key.
if (typeof customElements !== 'undefined' && !customElements.get('nile-layer')) {
  customElements.define('nile-layer', class extends HTMLElement {
    static get observedAttributes() { return ['paint']; }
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

const fonts = new Map();
async function glyphs({ font, text }) {
  if (!fonts.has(font)) fonts.set(font, fetch(font).then((response) => {
    if (!response.ok) throw new Error(`${font}: ${response.status}`);
    return response.arrayBuffer();
  }).then(parseTrueType));
  const read = await fonts.get(font);
  const outline = (letter) => {
    if (!read.has(letter)) throw new Error(`the page's font has no '${letter}'`);
    const { advance, beziers } = read.glyphFor(letter);
    return { advance, beziers };
  };
  return { ascent: read.ascent, glyphs: [...text].map(outline) };
}

async function answer(request) {
  switch (request.ask) {
    case 'run': return run(request);
    case 'gpu': return gpu(request);
    case 'paint': return paintInTurn(request);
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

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
//   → { id, error } when it cannot be done, saying why.
import * as rt from '../umgeni/src/cpu/runtime.js';
import { requestDevice } from '../umgeni/src/gpu/device.js';
import { createCoverageReadback } from '../umgeni/src/gpu/readback.js';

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

async function answer(request) {
  switch (request.ask) {
    case 'run': return run(request);
    case 'gpu': return gpu(request);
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

// A library compiled as its own derivative (the derivative pass), held to
// the interpreter on dual numbers: the same meaning, the same arithmetic of
// duals, once interpreted and once compiled. Kernel by kernel on random
// streams, as agree.ts does for the values; then whole pipelines, the
// stroker's mid-stream ⇒ among them, which the compiler has by then turned
// into ordinary kernels.
import { describe, expect, it } from 'vitest';
import { compileLibrary } from '../../runtime/compile.js';
import { dupCat, groupBy, pipeline, reduceBy, reverse, run } from '../../runtime/cpu/runtime.js';
import { dualToken, interpreter, type Run } from './interpret.js';
import { fixture, gezira, roda, strokeSources } from './sources.js';

let seed = 1;
const random = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
// Values that exercise branches (agree.ts), and derivatives a third of which are none.
const value = () => [0, 1, -1, 0.5, 2, 3.25, -2.75][Math.floor(random() * 7)] + (random() < 0.5 ? 0 : Math.round(random() * 160) / 16);
const moves = () => (random() < 0.3 ? 0 : value());

// The values bit for bit. The derivatives equal as numbers (a term left out
// because it is known to be zero can be -0 where the interpreter has 0),
// and only where the token's values are all finite: past a division by
// zero a derivative means nothing, and the two say different nothings.
function same(got: number[][], want: number[][], n: number, what: string): void {
  expect(got.length, `${what}: tokens`).toBe(want.length);
  got.forEach((t, i) => {
    const w = t.length / (1 + n);
    for (let j = 0; j < w; j++) expect(Object.is(t[j], want[i][j]), `${what} value ${i}.${j}: ${t[j]} vs ${want[i][j]}`).toBe(true);
    if (!want[i].slice(0, w).every(Number.isFinite)) return;
    for (let j = w; j < t.length; j++) {
      expect(t[j] === want[i][j] || (Number.isNaN(t[j]) && Number.isNaN(want[i][j])), `${what} derivative ${i}.${j}: ${t[j]} vs ${want[i][j]}`).toBe(true);
    }
  });
}

const library = ['types', 'bezier', 'stroke', 'rasterize', 'texture', 'compositor', 'gradient', 'filter'].map((n) => gezira(`${n}.nl`));
const rasterizers = [gezira('types.nl'), gezira('bezier.nl'), gezira('rasterize.nl'), gezira('texture.nl'), roda('rasterize-parallel.nl'), roda('rasterize-exact.nl')];
const PROGRAMS: [string, string[]][] = [
  ['gezira + paint scenes', [...library, fixture('paint-scenes.nl')]],
  ['the rasterizers', rasterizers],
];
const N = 2;

describe.each(PROGRAMS)('compiled derivative ≡ interpreter on duals, kernel by kernel: %s', (_, sources) => {
  const interpreted = interpreter(sources, N);
  for (const target of ['js', 'wasm'] as const) {
    const compiled = compileLibrary(sources, { directions: N, ...(target === 'wasm' ? { target } : {}) });
    it(`${target}: every kernel`, () => {
      const kernels = interpreted.kernels().filter((k) => k.name in compiled.api);
      // Twelve trials of each kernel; the interpreter is asked for them all at once.
      const trials: Run[] = kernels.flatMap((k) =>
        Array.from({ length: 12 }, (_, trial) => ({
          process: k.name,
          params: Array.from({ length: k.paramWidth }, value),
          input: Array.from({ length: 1 + (trial % 6) }, () => [...Array.from({ length: k.inputWidth }, value), ...Array.from({ length: k.inputWidth * N }, moves)]),
        })));
      // Parameters are constants to the compiled derivative: on duals, values that do not move.
      const still = (params: number[]) => dualToken(params, N, () => new Array<number>(params.length).fill(0));
      const wants = interpreted.runs(trials.map((t) => ({ ...t, params: still(t.params!) })));
      trials.forEach((t, i) => same(run(compiled.api[t.process](t.params), t.input.map((token) => [...token])), wants[i].output, N, t.process));
      expect(kernels.length).toBeGreaterThan(10);
    });
  }
});

describe('compiled derivative ≡ interpreter on duals, whole pipelines', () => {
  it('RasterizeExact: fusion, GroupBy and a ReduceBy that adds each direction\'s fields', () => {
    const points = [[19.1, 12.3], [14.2, 21.4], [8.7, 17.6], [3.9, 12.8], [9.3, 6.2], [16.8, 2.9]];
    const beziers = [[0, 1, 2], [2, 3, 4], [4, 5, 0]];
    const n = 2 * points.length;
    const input = beziers.map((b) => dualToken(b.flatMap((i) => points[i]), n, (d) => b.flatMap((i) => [d === 2 * i ? 1 : 0, d === 2 * i + 1 ? 1 : 0])));
    const kernel = interpreter(rasterizers, n).op;
    const add = (a: number, b: number) => a + b;
    const summed = Array.from({ length: 1 + n }, (_, j) => [{ index: 4 * j + 2, fn: add }, { index: 4 * j + 3, fn: add }]).flat();
    const want = run(pipeline([kernel('MonotoneBeziers'), kernel('DecomposeExact'), groupBy([1, 0]), reduceBy([1, 0], summed), kernel('WindScan'), kernel('SpansOf')]), input.map((t) => [...t]));
    for (const target of ['js', 'wasm'] as const) {
      const compiled = compileLibrary(rasterizers, { directions: n, ...(target === 'wasm' ? { target } : {}) });
      expect(compiled.unsupported).toEqual([]);
      same(run(compiled.api.RasterizeExact([]), input.map((t) => [...t])), want, n, `RasterizeExact (${target})`);
    }
    expect(want.length).toBeGreaterThan(40);
  });

  it('StrokeBezierPath: mid-stream ⇒ compiled away, DupCat and Reverse, with its parameters constant', () => {
    const sources = strokeSources();
    const params = [3, 2, 1]; // width, miter limit, cap
    const path = [[1, 1, 5, 0.5, 9, 2], [9, 2, 12, 5, 11, 9]];
    const n = 12;
    const input = path.map((t, i) => dualToken(t, n, (d) => Array.from({ length: 6 }, (_, k) => (d === 6 * i + k ? 1 : 0))));
    const still = dualToken(params, n, () => [0, 0, 0]);
    const interp = interpreter(sources, n).op;
    const want = run(pipeline([
      interp('SanitizeBezierPath'),
      dupCat(interp('StrokeOneSide', still), pipeline([reverse(), interp('ReverseBeziers'), interp('StrokeOneSide', still)])),
    ]), input.map((t) => [...t]));
    for (const target of ['js', 'wasm'] as const) {
      const compiled = compileLibrary(sources, { directions: n, ...(target === 'wasm' ? { target } : {}) });
      expect(compiled.unsupported).toEqual([]);
      same(run(compiled.api.StrokeBezierPath(params), input.map((t) => [...t])), want, n, `StrokeBezierPath (${target})`);
    }
    expect(want.length).toBeGreaterThan(10);
  });
});

describe('a derivative in many directions', () => {
  // Tokens 65 times as wide: gezira's DecomposeBeziers halves a long curve
  // many times over, and each half not yet taken waits on the stage's
  // worklist. The WebAssembly back end's worklist was sized in bytes, and
  // held ten such tokens.
  it('a Bezier 1000 pixels long through RasterizeParallel, 64 directions: wasm as JavaScript', () => {
    const n = 64;
    const input = [dualToken([3.3, 2.1, 480.2, 310.7, 990.4, 610.9], n, (d) => Array.from({ length: 6 }, (_, k) => (d % 6 === k ? 1 : 0)))];
    const js = run(compileLibrary(rasterizers, { directions: n }).api.RasterizeParallel([]), input.map((t) => [...t]));
    const wasm = run(compileLibrary(rasterizers, { directions: n, target: 'wasm' }).api.RasterizeParallel([]), input.map((t) => [...t]));
    expect(js.length).toBeGreaterThan(1000);
    same(wasm, js, n, 'RasterizeParallel');
  });

  // A token goes into a WebAssembly function as its parameters, and an
  // engine allows a function 1,000. A Bezier in 166 directions is 1,002
  // numbers, so its kernels stay in JavaScript, and nothing is refused.
  it('a Bezier in 166 directions, wider than WebAssembly takes: the same either way', () => {
    const n = 166;
    const input = [dualToken([3.3, 2.1, 8.2, 9.7, 12.4, 4.9], n, (d) => Array.from({ length: 6 }, (_, k) => (d % 6 === k ? 1 : 0)))];
    const js = run(compileLibrary(rasterizers, { directions: n }).api.RasterizeParallel([]), input.map((t) => [...t]));
    const wasm = run(compileLibrary(rasterizers, { directions: n, target: 'wasm' }).api.RasterizeParallel([]), input.map((t) => [...t]));
    expect(js.length).toBeGreaterThan(10);
    same(wasm, js, n, 'RasterizeParallel');
  });
});

describe('a worklist in WebAssembly', () => {
  // Each token leaves one behind on the worklist and goes round again, so
  // the list is as deep as the first number is large. In WebAssembly it
  // has room for 4,096 numbers; one more stops the module. (A pipeline,
  // since a kernel by itself is not compiled to WebAssembly.)
  const deep = [
    'Deep : Real >> Real\n    ∀ v\n        if v > 0\n            << 0 - 1\n            << v - 1\n        else\n            >> v\n',
    'Through : Real >> Real\n    ∀ v\n        >> v\n',
    'DeepThrough : Real >> Real\n    ⇒ Deep → Through\n',
  ];
  it('holds 4,096 tokens, as JavaScript does', () => {
    const inWasm = compileLibrary(deep, { target: 'wasm' });
    expect(inWasm.source).toContain('rt.wasmModule');
    const js = run(compileLibrary(deep).api.DeepThrough([]), [[4096]]);
    expect(js.length).toBe(4097);
    expect(run(inWasm.api.DeepThrough([]), [[4096]])).toEqual(js);
  });
  it('stops at one more, and runs rightly again afterwards', () => {
    const inWasm = compileLibrary(deep, { target: 'wasm' });
    expect(() => run(inWasm.api.DeepThrough([]), [[4097]])).toThrow();
    expect(run(inWasm.api.DeepThrough([]), [[10]]).length).toBe(11);
  });

  // The same with a sort after it. What the kernel sends before a sort
  // waits in a buffer, and the buffer starts where the worklist's stretch
  // of memory ends. Here the first token is sent, and waits there, before
  // the list fills to its last byte (2,048 tokens of two numbers). A list
  // that wrote one token past its end would write over it, and the sorted
  // stream would not be JavaScript's.
  const beforeASort = [
    'Pair <: (x, v : Real)\n',
    'DeepPairs : Pair >> Pair\n    ∀ (x, v)\n        >> (x, v)\n        if v > 0\n            << (0, 0 - 1)\n            << (x + 1, v - 1)\n',
    'ThroughPairs : Pair >> Pair\n    ∀ P\n        >> P\n',
    'DeepSorted : Pair >> Pair\n    ⇒ DeepPairs → SortBy (@x) → ThroughPairs\n',
  ];
  it('filled to its last byte, leaves what lies after it in memory alone', () => {
    const inWasm = compileLibrary(beforeASort, { target: 'wasm' });
    expect(inWasm.source).toContain('rt.wasmModule');
    const js = run(compileLibrary(beforeASort).api.DeepSorted([]), [[0, 2048]]);
    expect(js.length).toBe(2 * 2048 + 1);
    expect(js.filter(([, v]) => v === 2048)).toEqual([[0, 2048]]); // the token that waits next to the list
    expect(run(inWasm.api.DeepSorted([]), [[0, 2048]])).toEqual(js);
    expect(() => run(inWasm.api.DeepSorted([]), [[0, 2049]])).toThrow(); // and that was the last byte
  });
});

describe('what has no derivative says so', () => {
  it('a ReduceBy by an operator other than +, a DupZip, and what uses them', () => {
    const sources = [
      gezira('types.nl'), gezira('bezier.nl'), gezira('rasterize.nl'), gezira('texture.nl'),
      'Highest : EdgeSample >> EdgeSample\n    ⇒ GroupBy (@y) → ReduceBy (@y; a ⊕ ▷)\n',
      'Both : Point >> (Point, Point)\n    ⇒ DupZip (TransformPoints ((1, 0, 0, 1, 0, 0)), TransformPoints ((2, 0, 0, 2, 0, 0)))\n',
      'ThenHighest : Bezier >> EdgeSample\n    ⇒ DecomposeBeziers → Highest\n',
    ];
    const plain = compileLibrary(sources);
    expect(plain.unsupported).toEqual([]);
    const refused = compileLibrary(sources, { directions: 1 }).unsupported;
    expect(refused.map((u) => u.name).sort()).toEqual(['Both', 'Highest', 'ThenHighest']);
    for (const u of refused) expect(u.reason).toMatch(/^no derivative: /);
  });
});

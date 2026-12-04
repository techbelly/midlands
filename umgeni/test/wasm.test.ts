// The WebAssembly back end (Umgeni.Wasm) against the JavaScript one: wasm f64 is
// IEEE-identical to JS numbers, so every fused run compiled to wasm must
// produce BIT-IDENTICAL output. Inputs are the oracle suites' cases;
// notebook/test/wasm.test.ts does the same for the text and tiger demos.
import { describe, expect, it } from 'vitest';
import { compileLibrary, makeStreamer } from '../../runtime/compile.js';
import { collect, gezira, paintOracle, paintSources, strokeOracle, strokeSources } from './sources.js';

function both(sources: string[], process: string, cases: { params?: number[]; input: number[][] }[]) {
  const js = compileLibrary(sources);
  const wasm = compileLibrary(sources, { target: 'wasm' });
  expect(wasm.source).toContain('rt.wasmPipeline(');
  for (const c of cases) {
    const run = (p: typeof js) => collect(makeStreamer(p, process, c.params ?? []), c.input);
    const a = run(js);
    expect(a.length).toBeGreaterThan(0);
    expect(run(wasm)).toEqual(a); // toEqual on numbers: exact (Object.is per element)
  }
}

describe('wasm backend: bit-identical to JS', () => {
  it('gezira strokes (mid-stream ⇒, generators, DupCat, Reverse)', () => {
    const cases = strokeOracle();
    for (const p of ['StrokeBezierPath', 'StrokeOneSide']) both(strokeSources(), p, cases.filter((c) => c.process === p));
  });

  it('a pipeline of sorts alone has no kernel to compile, and is left to JavaScript', () => {
    const sources = [gezira('types.nl'), 'InRows : EdgeSample >> EdgeSample\n    ⇒ SortBy (@x) → SortBy (@y)\n'];
    const samples = [[3, 2, 0.5, 1], [1, 2, 0.25, 1], [2, 1, 1, 1], [1, 1, 0.5, 0.5]];
    const sorted = (library: ReturnType<typeof compileLibrary>) => collect(makeStreamer(library, 'InRows', []), samples);
    expect(sorted(compileLibrary(sources, { target: 'wasm' }))).toEqual(sorted(compileLibrary(sources)));
    expect(sorted(compileLibrary(sources)).map(([x, y]) => [x, y])).toEqual([[1, 1], [2, 1], [1, 2], [3, 2]]);
  });

  it('gezira paint library (templates, DupZip, filters)', () => {
    for (const c of paintOracle()) both(paintSources(), c.process, [c]);
  });
});

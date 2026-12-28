import { describe, expect, it } from 'vitest';
import { collect, strokeOracle, strokeSources } from './sources.js';
import { compileLibrary, makeStreamer } from '../../runtime/compile.js';

const cases = strokeOracle();
const sources = strokeSources();

describe.each([
  ['fused + cse', {}],
  ['unfused, no cse', { fuse: false, cse: false }],
])('gezira stroke.nl vs the original runtime (%s)', (_, opts) => {
  const library = compileLibrary(sources, opts);
  for (const process of [...new Set(cases.map((c) => c.process))]) {
    it(process, () => {
      for (const c of cases.filter((x) => x.process === process)) {
        const out = collect(makeStreamer(library, c.process, c.params), c.input);
        expect(out.length).toBe(c.output.length);
        out.forEach((t, i) => t.forEach((x, j) => expect(Math.abs(x - c.output[i][j])).toBeLessThan(1e-6)));
      }
    });
  }
});

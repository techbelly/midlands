import { describe, expect, it } from 'vitest';
import { compileLibrary, LowerError } from '../../runtime/compile.js';
import { run } from '../../runtime/cpu/runtime.js';
import { gezira, roda } from './sources.js';

const asked = `
Wavy : Texture
    ∀ P
        s = | (| P.x × 0.37 + P.y × 0.23 - 1 | % 2 - 1) |
        t = | (| P.x × 0.11 - P.y × 0.41 - 1 | % 2 - 1) |
        >> (s, s × t, s × (1 - t), s × t × t)
AskOnce : Point >> Ask
    ∀ (x, y)
        >> (x, y, 1, (x, y))
GezirasBilinear (M : Matrix) : Point >> Color
    ⇒ TransformPoints (M) → BilinearFilter (Wavy)
RodasBilinear (M : Matrix) : Point >> Pixel
    ⇒ AskOnce → AskElsewhere (TransformPoints (M)) → AskBilinear → Answer (Wavy)
GezirasBlur (f : Real, M : Matrix) : Point >> Color
    ⇒ TransformPoints (M) → GaussianBlur1x5 (f, GaussianBlur5x1 (f, BilinearFilter (Wavy)))
RodasBlur (f : Real, M : Matrix) : Point >> Pixel
    ⇒ AskOnce → AskElsewhere (TransformPoints (M)) → AskBlur5 (f, (0, 1)) → AskBlur5 (f, (1, 0)) → AskBilinear → Answer (Wavy)
`;
const sources = [
  ...['types.nl', 'bezier.nl', 'texture.nl', 'filter.nl'].map(gezira),
  ...['spans.nl', 'over.nl', 'filter.nl'].map(roda),
  asked,
];
const library = compileLibrary(sources);
const js = library.api;
const wasm = compileLibrary(sources, { target: 'wasm' }).api;

let seed = 2468;
const random = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const pixels = (n: number) => {
  const all: number[][] = [];
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) all.push([x + 0.5, y + 0.5]);
  return all.sort(() => random() - 0.5);
};
const matrix = () => [0.6 + random(), random() - 0.5, random() - 0.5, 0.6 + random(), random() * 9, random() * 9];
const byPixel = (rows: number[][]) => new Map(rows.map((r) => [`${r[0]},${r[1]}`, r.slice(2)]));

describe('filters as asks (roda/filter.nl)', () => {
  for (const [name, api] of [['JavaScript', js], ['WebAssembly', wasm]] as const) {
    it(`bilinear: gezira's colours to the last bit, whatever order the pixels come in (${name})`, () => {
      for (let round = 0; round < 20; round++) {
        const points = pixels(12);
        const M = matrix();
        const want = run(api.GezirasBilinear(M), points.map((p) => [...p]));
        const got = byPixel(run(api.RodasBilinear(M), points.map((p) => [...p])));
        expect(got.size).toBe(points.length);
        points.forEach((p, i) => expect(got.get(`${p[0]},${p[1]}`)).toEqual(want[i]));
      }
    });
    it(`a blur of a blur of a filter is three stages in a row (${name})`, () => {
      const points = pixels(10);
      const M = matrix();
      const want = run(api.GezirasBlur([0.3, ...M]), points.map((p) => [...p]));
      const got = byPixel(run(api.RodasBlur([0.3, ...M]), points.map((p) => [...p])));
      let worst = 0;
      points.forEach((p, i) => got.get(`${p[0]},${p[1]}`)!.forEach((c, k) => (worst = Math.max(worst, Math.abs(c - want[i][k])))));
      expect(worst).toBeLessThan(1e-12);
    });
  }
  it("lowers to the GPU, where gezira's waits on a zip", () => {
    expect(library.lower('RodasBlur', [16, 16], { appended: 6 }).grids).toHaveLength(4);
    expect(() => library.lower('GezirasBilinear', [16, 16], { appended: 4 })).toThrow(LowerError);
    expect(() => library.lower('GezirasBilinear', [16, 16], { appended: 4 })).toThrow(/DupZip needs the whole stream in order/);
  });
});

const zips = `
Sum : Point >> Real
    ∀ (x, y)
        >> x + y
Turned (k : Real) : Point >> Point
    ∀ (x, y)
        >> (k × y, -x)
Spread : Real >> Color
    ∀ v
        >> (v, v + 1, v × v, 1 - v)
Left : Point >> (Real, Point)
    ⇒ DupZip (Sum, (→))
Right (k : Real) : Point >> (Point, Point)
    ⇒ DupZip ((→), Turned (k))
Both (k : Real) : Point >> (Color, Point)
    ⇒ DupZip (Turned (k) → Sum → Spread, Turned (k + 1) → Turned (2))
Nested (k : Real) : Point >> ((Real, Point), Color)
    ⇒ DupZip (DupZip (Sum, Turned (k)), Sum → Spread)
`;

describe('a zip of maps is a row of kernels', () => {
  const zipSources = [gezira('types.nl'), zips];
  const fused = compileLibrary(zipSources);
  const cases: [string, number[]][] = [['Left', []], ['Right', [3]], ['Both', [0.5]], ['Nested', [-2]]];
  const points = Array.from({ length: 50 }, () => [random() * 10 - 5, random() * 10 - 5]);
  for (const [target, api] of [['JavaScript', fused.api], ['WebAssembly', compileLibrary(zipSources, { target: 'wasm' }).api]] as const) {
    it(`gives what the zip gives when it is left a zip (${target})`, () => {
      const zipped = compileLibrary(zipSources, { fuse: false }).api;
      for (const [name, params] of cases) expect(run(api[name](params), points.map((p) => [...p]))).toEqual(run(zipped[name](params), points.map((p) => [...p])));
    });
  }
  it('so the GPU takes it', () => {
    for (const [name] of cases) expect(fused.lower(name, [1], { appended: 6 }).passes).toHaveLength(1);
  });
});

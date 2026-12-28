// roda/stroke.nl on the tiger: every path the tiger strokes, outlined by
// gezira's stroker a subpath at a time, as the page does, and by roda's
// with the whole path in one stream. The two give the same beziers to the
// last bit, in another order. (The tiger has no path through one of its own
// corners, which is where roda's stroker would fall short: stroke.test.ts
// in umgeni.)
import { describe, expect, it } from 'vitest';
import { compileLibrary } from '../../runtime/compile.js';
import { librarySourceTexts, read } from '../src/sources.js';
import { parseSvg } from '../src/vector/svg.js';
import { fitView } from '../src/vector/tiger.js';

const whole = `
SvgStrokeWhole (V, R : Matrix, w, minw, l, c : Real) : Cubic >> Bezier
    ⇒ TransformCubics (V ∘ R) → FlattenCubics → StrokePath ((w × √|∆(V ∘ R)|) ▷ minw, l, c)
`;
const sources = [...librarySourceTexts('notebook/nl/vector.nl-lib'), read('roda/stroke.nl'), whole];
const byNumbers = (p: number[], q: number[]) => {
  const differs = p.findIndex((x, i) => x !== q[i]);
  return differs < 0 ? 0 : p[differs] - q[differs];
};
const sorted = (tokens: number[][]) => tokens.map((t) => t.map((x) => x + 0)).sort(byNumbers);

describe.each([['JavaScript', {}], ['WebAssembly', { target: 'wasm' as const }]])("the tiger's strokes, by roda's stroker (%s)", (_, options) => {
  const nile = compileLibrary(sources, options).api;
  const tiger = parseSvg(read('notebook/tiger.svg'), nile);
  const stroked = tiger.paths.filter((path) => path.stroke);

  it.each([200, 680, 1360])("are gezira's beziers at %i across", (size) => {
    expect(stroked.length).toBe(78);
    for (const path of stroked) {
      const how = { V: fitView(size, size), R: tiger.matrix, w: path.strokeWidth, minw: 0.75, l: 4, c: 0 };
      const aSubpathAtATime = path.subpaths.flatMap((subpath) => nile.SvgStroke(how).run(subpath.map((cubic) => [...cubic])));
      const together = nile.SvgStrokeWhole(how).run(path.subpaths.flat().map((cubic) => [...cubic]));
      expect(together.length).toBeGreaterThan(0);
      expect(sorted(together)).toEqual(sorted(aSubpathAtATime));
    }
  });
});

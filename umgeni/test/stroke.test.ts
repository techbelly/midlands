import { describe, expect, it } from 'vitest';
import { compileLibrary, LowerError } from '../../runtime/compile.js';
import { run } from '../../runtime/cpu/runtime.js';
import { interpreter } from './interpret.js';
import { fixture, gezira, roda, strokeOracle } from './sources.js';

const toPixels = `
EndsAtPoints : Bezier >> End
    ⇒ EndsOf → GroupBy (@y, @x) → ReduceBy (@y, @x; u ⊕ +, v ⊕ +, a ⊕ +, d ⊕ +)
SidesToPixels (o : Real) : Bezier >> CoveragePoint
    ⇒ SanitizeBezierPath → StrokeSides (o) → RasterizePixels
CornersToPixels (o, l, c : Real) : Corner >> CoveragePoint
    ⇒ TurnCorners (o, l, c) → RasterizePixels
StrokeToPixels (w, l, c : Real) : Bezier >> CoveragePoint
    ⇒ StrokePath (w, l, c) → RasterizePixels
`;
const sources = [
  ...['types.nl', 'bezier.nl', 'stroke.nl', 'rasterize.nl', 'texture.nl'].map(gezira),
  ...['rasterize-parallel.nl', 'stroke.nl'].map(roda),
  fixture('stroke-pieces.nl'),
  toPixels,
];
const library = compileLibrary(sources);
const js = library.api;
const wasm = compileLibrary(sources, { target: 'wasm' }).api;

const copy = (tokens: number[][]) => tokens.map((t) => [...t]);
const byNumbers = (p: number[], q: number[]) => {
  const differs = p.findIndex((x, i) => x !== q[i]);
  return differs < 0 ? 0 : p[differs] - q[differs];
};
// The tokens in an order of their own, with -0 as 0.
const sorted = (tokens: number[][]) => tokens.map((t) => t.map((x) => x + 0)).sort(byNumbers);
const sameBeziers = (got: number[][], want: number[][]) => expect(sorted(got)).toEqual(sorted(want));

const gezirasStroke = (api: typeof js, style: number[], path: number[][]) => run(api.StrokeBezierPath(style), copy(path));
const stroke = (api: typeof js, style: number[], path: number[][]) => run(api.StrokePath(style), copy(path));

let seed = 12345;
const random = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const point = () => [Math.round(random() * 3200) / 16, Math.round(random() * 3200) / 16];
const between = (a: number[], b: number[]) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
// A path of beziers on a sixteenth-of-a-pixel grid, some straight, now and then one of no length.
function path(length: number, closed: boolean): number[][] {
  const beziers: number[][] = [];
  const first = point();
  let at = first;
  for (let i = 0; i < length; i++) {
    const kind = random();
    const to = closed && i === length - 1 ? first : point();
    if (kind > 0.93) beziers.push([...at, ...at, ...at]);
    beziers.push([...at, ...(kind < 0.2 ? between(at, to) : point()), ...to]);
    at = to;
  }
  return beziers;
}
const somePath = (most: number, closed = random() < 0.5) => path(1 + Math.floor(random() * most), closed);
// Join (round if negative, else a miter's limit), then cap (round if negative, else squared off).
const STYLES = [[-1, -1], [-1, 0], [-1, 1], [4, -1], [4, 0], [4, 1], [1.5, 0], [0, 1]];
const style = (k: number) => [0.5 + random() * 20, ...STYLES[k % STYLES.length]];

describe("roda's stroke, held to gezira's", () => {
  it('gives what the 2012 runtime gave for StrokeBezierPath', () => {
    const cases = strokeOracle().filter((c) => c.process === 'StrokeBezierPath');
    expect(cases.length).toBe(27);
    for (const c of cases) {
      const got = sorted(stroke(js, c.params!, c.input));
      const recorded = sorted(c.output);
      expect(got.length).toBe(recorded.length);
      for (const bezier of got) expect(recorded.some((r) => r.every((x, i) => Math.abs(x - bezier[i]) < 1e-6))).toBe(true);
      sameBeziers(got, gezirasStroke(js, c.params!, c.input));
    }
  });

  it("gives gezira's beziers for a path, closed or not, in JavaScript and in WebAssembly", () => {
    for (let k = 0; k < 800; k++) {
      const [beziers, how] = [somePath(7), style(k)];
      const want = gezirasStroke(js, how, beziers);
      sameBeziers(stroke(js, how, beziers), want);
      sameBeziers(stroke(wasm, how, beziers), want);
    }
  });

  it("gives, for several paths in one stream, gezira's beziers for each", () => {
    for (let k = 0; k < 300; k++) {
      const [paths, how] = [Array.from({ length: 1 + Math.floor(random() * 5) }, () => somePath(5)), style(k)];
      sameBeziers(stroke(js, how, paths.flat()), paths.flatMap((each) => gezirasStroke(js, how, each)));
    }
  });

  it('gives, for pieces that do not close, the beziers of the stroker roda had for dashes', () => {
    for (let k = 0; k < 300; k++) {
      const [pieces, how] = [Array.from({ length: 1 + Math.floor(random() * 5) }, () => somePath(5, false)).flat(), style(k)];
      sameBeziers(stroke(js, how, pieces), run(js.StrokePieces(how), copy(pieces)));
    }
  });
  it('joins a piece that closes, with another beside it, where the stroker roda had for dashes caps one side of it', () => {
    const line = (a: number[], b: number[]) => [...a, ...between(a, b), ...b];
    const triangle = [line([10, 10], [60, 10]), line([60, 10], [30, 50]), line([30, 50], [10, 10])];
    const beside = [line([100, 100], [150, 120])];
    const how = [6, 4, 0];
    sameBeziers(stroke(js, how, [...triangle, ...beside]), [...gezirasStroke(js, how, triangle), ...gezirasStroke(js, how, beside)]);
    expect(sorted(run(js.StrokePieces(how), copy([...triangle, ...beside])))).not.toEqual(sorted(stroke(js, how, [...triangle, ...beside])));
  });

  // Four short of gezira's: a join on each side for each of the two times the path passes.
  it('leaves a corner the path passes through twice without its joins', () => {
    const line = (a: number[], b: number[]) => [...a, ...between(a, b), ...b];
    const middle = [50, 50];
    const eight = [line(middle, [90, 20]), line([90, 20], [90, 80]), line([90, 80], middle), line(middle, [10, 20]), line([10, 20], [10, 80]), line([10, 80], middle)];
    const how = [6, -1, 0];
    const [got, want] = [sorted(stroke(js, how, eight)), sorted(gezirasStroke(js, how, eight))];
    expect(want.length - got.length).toBe(4);
    for (const bezier of got) expect(want).toContainEqual(bezier);
  });
});

describe("roda's stroke: interpreter ≡ compiler, kernel by kernel", () => {
  const interpreted = interpreter(sources);
  for (const how of [[9, -1, -1], [5, 4, 1]]) {
    it(`on a path stroked ${how.join(', ')}`, () => {
      const half = how[0] / 2;
      const sanitized = run(js.SanitizeBezierPath([]), copy([...somePath(4, true), ...somePath(3, false)]));
      const corners = run(js.CornersAt([]), run(js.EndsAtPoints([]), copy(sanitized)));
      const stages: [string, number[], number[][]][] = [
        ['BothWays', [], sanitized],
        ['OffsetCurves', [half], run(js.BothWays([]), copy(sanitized))],
        ['EndsOf', [], sanitized],
        ['CornersAt', [], run(js.EndsAtPoints([]), copy(sanitized))],
        ['TurnCorners', [half, how[1], how[2]], corners],
      ];
      const answers = interpreted.runs(stages.map(([process, params, input]) => ({ process, params, input })));
      stages.forEach(([process, params, input], at) => {
        const compiled = run(js[process](params), copy(input));
        expect(compiled.length, process).toBeGreaterThan(0);
        expect(answers[at].output.length, process).toBe(compiled.length);
        compiled.forEach((token, i) => token.forEach((x, j) => expect(Object.is(answers[at].output[i][j], x), `${process} token ${i} number ${j}`).toBe(true)));
      });
    });
  }
});

describe("roda's stroke on the graphics processor", () => {
  const passes = (name: string) => library.lower(name, [200, 200], 'coverage').passes.map((pass) => pass.name);
  it('lowers the sides, and the corners once they are found', () => {
    expect(passes('SidesToPixels')).toEqual(['SanitizeBezierPath → BothWays → OffsetCurves → DecomposeBeziers', 'WindScan → SpansOf → ExpandSpans']);
    expect(passes('CornersToPixels')).toEqual(['TurnCorners → DecomposeBeziers', 'WindScan → SpansOf → ExpandSpans']);
  });
  it('refuses the whole, for the order DupCat promises', () => {
    expect(() => library.lower('StrokeToPixels', [200, 200], 'coverage')).toThrow(LowerError);
    expect(() => library.lower('StrokeToPixels', [200, 200], 'coverage')).toThrow(/DupCat needs the whole stream in order/);
  });
});

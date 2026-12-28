// roda/stroke.nl: a stroke as three things added up, with no order: each
// bezier's two sides, a join where one bezier arrives at the point another
// leaves, and a cap at an end that meets nothing. It is held to gezira's
// stroker, which walks the path down one side and back up the other: the
// two give the same beziers, to the last bit, in another order. So a
// comparison here sorts both.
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
// The tokens in an order of their own (and -0 as 0, which a sum by point can turn one into).
const byNumbers = (p: number[], q: number[]) => {
  const differs = p.findIndex((x, i) => x !== q[i]);
  return differs < 0 ? 0 : p[differs] - q[differs];
};
const sorted = (tokens: number[][]) => tokens.map((t) => t.map((x) => x + 0)).sort(byNumbers);
const sameBeziers = (got: number[][], want: number[][]) => expect(sorted(got)).toEqual(sorted(want));

const gezirasStroke = (api: typeof js, style: number[], path: number[][]) => run(api.StrokeBezierPath(style), copy(path));
const stroke = (api: typeof js, style: number[], path: number[][]) => run(api.StrokePath(style), copy(path));

// Paths to stroke: beziers on a sixteenth-of-a-pixel grid, some straight,
// with now and then one of no length; closed or not.
let seed = 12345;
const random = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const point = () => [Math.round(random() * 3200) / 16, Math.round(random() * 3200) / 16];
const between = (a: number[], b: number[]) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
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
// Width, then join (round where negative, else a miter's limit), then cap (round where negative, else how far it is squared off).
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

  // gezira's stroker takes one path; a host ran it once for each. This one
  // takes them together, since nothing in it is the first or the last.
  it("gives, for several paths in one stream, gezira's beziers for each", () => {
    for (let k = 0; k < 300; k++) {
      const [paths, how] = [Array.from({ length: 1 + Math.floor(random() * 5) }, () => somePath(5)), style(k)];
      sameBeziers(stroke(js, how, paths.flat()), paths.flatMap((each) => gezirasStroke(js, how, each)));
    }
  });

  // The stroker roda had for dashes (fixtures/stroke-pieces.nl) joins a
  // bezier to the next where they meet and caps where they do not. Of
  // pieces that do not close it gives the same beziers. Of a piece that
  // closes, with others beside it, it does not: it joins that piece's ends
  // on one side and caps them on the other, where this stroker joins both,
  // as gezira does for the piece alone.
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

  // The limit. Ends are brought together by the point they share, so where
  // two beziers arrive at a point and two leave it, nothing says which goes
  // with which, and the corner gets no join: a figure of eight through its
  // own middle is four beziers short of gezira's, a join on each side for
  // each of the two times the path passes.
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

// The interpreter (Nile's meaning read with numbers) against the compiler,
// each kernel on the tokens that reach it when a path is stroked. The test
// of every kernel on random tokens (semantics.test.ts) does not list this
// file: TurnCorners, as gezira's RoundJoin, cuts an arc in two until its
// parts turn little enough, which ends for the unit vectors CornersAt gives
// it and not for any two vectors whatever.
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

// What the graphics processor's lowering makes of it. The sides and the
// turning of corners are kernels that keep nothing, and lower as they are,
// with the rasterizer after them. The whole stroke is refused, for the
// DupCat that adds sides to corners: it promises an order nothing after it
// reads. (Bringing ends together by point lowers too, but to a grid, which
// takes a key to the pixel it is in; two ends are one point there only if
// they share a pixel, so that plan would not be this stroke.)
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

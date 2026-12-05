// A stretch of a pipeline that works key by key is written without its
// sort: GroupBy, kernels that keep nothing or keep it by the key, ReduceBy
// (Umgeni.ByKey says when, Umgeni.Js writes it, rt.byKey runs it). It must
// give what the sort would have, to the last bit. So each such pipeline is
// run here beside the same stages put together by hand from the runtime's
// own sort and reduction, on keys that make a grid and on keys that do not;
// and pipelines that only look like one are shown to keep their sort.
// Kernels just before the GroupBy that keep nothing and hand the key on
// are part of the stretch too.
import { describe, expect, it } from 'vitest';
import { compileLibrary } from '../../runtime/compile.js';
import { groupBy, pipeline, reduceBy, run, type Op } from '../../runtime/cpu/runtime.js';
import { gezira, roda } from './sources.js';

const others = `
Most (m : Real) : Pixel >> Pixel
    ⇒ GroupBy (@x) → ReduceBy (@x; y ⊕ ▷)

Counted : Pixel >> Pixel
    n = 0
    ∀ (x, y, C)
        n' = n + 1
        >> (x, y, C × n)

KeepsItsOwn : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → Counted → ReduceBy (@y, @x; C ⊕ +)

ByRow : Pixel >> Pixel
    ∀ (x, y, C) with n = +[ 1 ] by @y
        >> (x, y, C × n)

ByAnotherKey : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → ByRow → ReduceBy (@y, @x; C ⊕ +)

Moved : Pixel >> Pixel
    ∀ (x, y, C)
        >> (x + 1, y, C)

KeyNotHandedOn : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → Moved → ReduceBy (@y, @x; C ⊕ +)

Spread : Pixel >> Pixel
    ∀ (x, y, C)
        if C.a > 0
            >> (x, y, C)
            << (x, y, C - 1)

FeedsItself : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → Spread → ReduceBy (@y, @x; C ⊕ +)

Twice : Pixel >> Pixel
    ∀ (x, y, C)
        if C.a > 1/2
            >> (x, y, C)
            >> (x, y, C × 2)

SomeTwice : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → Twice → Showing → ReduceBy (@y, @x; C ⊕ +)

CountedFirst : Pixel >> Pixel
    ⇒ Counted → MixFrontFirst
`;
const sources = [gezira('types.nl'), gezira('bezier.nl'), gezira('rasterize.nl'), gezira('texture.nl'), roda('spans.nl'), roda('over.nl'), roda('rasterize-parallel.nl'), others];
const library = compileLibrary(sources);
const api = library.api;

// A process as the compiler wrote it.
const written = (name: string): string => {
  const from = library.source.indexOf(`R[${JSON.stringify(name)}] = `);
  const to = [library.source.indexOf('\nR[', from + 1), library.source.indexOf('\nrt.nameParams', from)].filter((at) => at > 0);
  return library.source.slice(from, Math.min(...to));
};

const plus = (a: number, b: number) => a + b;
const sumOf = (...indexes: number[]) => indexes.map((index) => ({ index, fn: plus }));
const copy = (tokens: number[][]) => tokens.map((t) => [...t]);
const same = (got: number[][], want: number[][]) => {
  expect(got.length).toBe(want.length);
  got.forEach((token, i) => token.forEach((value, j) => { if (!Object.is(value, want[i][j])) throw new Error(`token ${i}, number ${j}: ${value} where the sort gives ${want[i][j]}`); }));
};

let seed = 7;
const random = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
const colour = () => [random(), random(), random(), random()];
// Pixels (x, y, colour), with what an x and a y may be said by the caller.
const pixels = (count: number, x: () => number, y: () => number): number[][] => Array.from({ length: count }, () => [x(), y(), ...colour()]);
const within = (n: number) => () => Math.floor(random() * n);
const streams: [string, () => number[][]][] = [
  ['pixels\' middles, many to a pixel', () => pixels(4000, () => within(20)() + 0.5, () => within(12)() + 0.5)],
  ['whole numbers, some below nought', () => pixels(1500, () => within(30)() - 11, () => within(9)() - 4)],
  ['one token', () => pixels(1, () => 3.5, () => 2.5)],
  ['a few tokens far apart', () => pixels(12, () => within(4)() * 100000 + 0.5, () => within(3)() * 70000 + 0.5)],
  ['keys that are on no grid', () => pixels(900, () => within(15)() / 7, () => within(6)() * 0.3)],
  ['whole numbers and halves together', () => pixels(900, () => within(15)() / 2, () => within(6)() + 0.5)],
];

describe('a stretch by key gives what its sort would', () => {
  it('is how the picture\'s sum, the rasterizer\'s sums and a reduction by another operator are written', () => {
    for (const name of ['MixFrontFirst', 'MixPainted', 'RasterizeParallel', 'Most', 'SomeTwice', 'CountedFirst']) {
      expect(written(name), name).toContain('rt.byKey(');
      expect(written(name), name).not.toContain('rt.groupBy(');
      expect(written(name), name).not.toContain('rt.reduceBy(');
    }
  });

  describe.each(streams)('%s', (_, stream) => {
    const tokens = stream();

    it('a running product by pixel and a sum', () => {
      const bySort = pipeline([groupBy([1, 0]), api.Showing([]), reduceBy([1, 0], sumOf(2, 3, 4, 5))]);
      same(run(api.MixFrontFirst([]), copy(tokens)), run(bySort, copy(tokens)));
    });

    it('a kernel that says a token twice, or not at all, before one that keeps a product', () => {
      const bySort = pipeline([groupBy([1, 0]), api.Twice([]), api.Showing([]), reduceBy([1, 0], sumOf(2, 3, 4, 5))]);
      same(run(api.SomeTwice([]), copy(tokens)), run(bySort, copy(tokens)));
    });

    it('a reduction by one key, taking the most of another field', () => {
      const bySort = pipeline([groupBy([0]), reduceBy([0], [{ index: 1, fn: (a, b) => (a > b ? a : b) }])]);
      same(run(api.Most([0]), copy(tokens)), run(bySort, copy(tokens)));
    });
  });

  it('takes in a kernel before the grouping that keeps nothing and hands the key on, and leaves one that keeps something', () => {
    // Covered is before the GroupBy, and its tokens go to their cells without being a stream.
    expect(written('MixPainted')).toContain('by key: Covered, then Showing, then ReduceBy');
    expect(written('CountedFirst')).toContain('run: Counted');
    expect(written('CountedFirst')).toContain('by key: Showing, then ReduceBy');
    const painted = Array.from({ length: 3000 }, () => [...colour(), within(20)() + 0.5, within(12)() + 0.5, random(), 0]);
    const paintedBySort = pipeline([api.Covered([]), groupBy([1, 0]), api.Showing([]), reduceBy([1, 0], sumOf(2, 3, 4, 5))]);
    same(run(api.MixPainted([]), copy(painted)), run(paintedBySort, copy(painted)));
    const tokens = streams[0][1]();
    const countedBySort = pipeline([api.Counted([]), groupBy([1, 0]), api.Showing([]), reduceBy([1, 0], sumOf(2, 3, 4, 5))]);
    same(run(api.CountedFirst([]), copy(tokens)), run(countedBySort, copy(tokens)));
  });

  it('the rasterizer: edge samples summed by pixel, and what follows them', () => {
    const point = () => [random() * 40, random() * 30];
    const beziers = Array.from({ length: 60 }, () => [...point(), ...point(), ...point()]);
    const bySort: Op = pipeline([api.DecomposeBeziers([]), groupBy([1, 0]), reduceBy([1, 0], sumOf(2, 3)), api.WindScan([]), api.SpansOf([])]);
    const spans = run(api.RasterizeParallel([]), copy(beziers));
    expect(spans.length).toBeGreaterThan(100);
    same(spans, run(bySort, copy(beziers)));
  });

  it('keeps the sort where a kernel between keeps something of its own, keeps by another key, moves the key, or feeds itself', () => {
    for (const name of ['KeepsItsOwn', 'ByAnotherKey', 'KeyNotHandedOn', 'FeedsItself']) {
      expect(library.unsupported.map((refused) => refused.name)).not.toContain(name);
      expect(written(name), name).toContain('rt.groupBy(');
      expect(written(name), name).not.toContain('rt.byKey(');
    }
  });

  // The stage holds a row for each key and never the stream, so a stream
  // may come in as many parts as it likes.
  describe('a stream that comes a part at a time', () => {
    const inParts = (name: string, parts: number[][][]): number[][] => {
      const op = api[name]([]);
      const out: number[][] = [];
      op.setEmit((t) => void out.push(t));
      for (const part of parts) op.pushAll!(copy(part));
      op.end();
      return out;
    };
    const tokenByToken = (name: string, tokens: number[][]): number[][] => {
      const op = api[name]([]);
      const out: number[][] = [];
      op.setEmit((t) => void out.push(t));
      for (const t of copy(tokens)) op.push(t);
      op.end();
      return out;
    };
    const cut = (tokens: number[][], sizes: number[]): number[][][] => {
      const parts: number[][][] = [];
      let at = 0;
      for (let i = 0; at < tokens.length; i++) parts.push(tokens.slice(at, (at += sizes[i % sizes.length])));
      return parts;
    };

    it.each(streams)('%s: in parts and token by token as all at once', (_, stream) => {
      const tokens = stream();
      for (const name of ['MixFrontFirst', 'SomeTwice']) {
        const atOnce = run(api[name]([]), copy(tokens));
        same(inParts(name, cut(tokens, [1, 7, 300, 2, 1000])), atOnce);
        same(tokenByToken(name, tokens), atOnce);
      }
    });

    it('whose keys spread out as it goes: downwards, upwards, and across', () => {
      // A small patch first, then rows above and below it and columns either side, then the whole.
      const patch = pixels(60, () => 40.5 + within(3)(), () => 40.5 + within(3)());
      const above = pixels(200, () => 30.5 + within(25)(), () => 5.5 + within(30)());
      const below = pixels(200, () => 35.5 + within(10)(), () => 44.5 + within(60)());
      const left = pixels(200, () => 0.5 + within(40)(), () => 38.5 + within(6)());
      const right = pixels(200, () => 43.5 + within(900)(), () => 38.5 + within(6)());
      const all = pixels(3000, () => 0.5 + within(950)(), () => 0.5 + within(110)());
      const parts = [patch, above, below, left, right, all];
      const bySort = pipeline([groupBy([1, 0]), api.Showing([]), reduceBy([1, 0], sumOf(2, 3, 4, 5))]);
      same(inParts('MixFrontFirst', parts), run(bySort, copy(parts.flat())));
      same(tokenByToken('MixFrontFirst', parts.flat()), run(bySort, copy(parts.flat())));
    });

    it('whose keys leave the grid part of the way through', () => {
      const onGrid = pixels(500, () => within(20)() + 0.5, () => within(12)() + 0.5);
      const offGrid = pixels(500, () => within(40)() / 4, () => within(24)() / 4);
      const farOff = pixels(4, () => within(2)() * 1e9 + 0.5, () => within(2)() * 1e9 + 0.5);
      for (const parts of [[onGrid, offGrid, onGrid], [onGrid, farOff, onGrid], [offGrid, onGrid]]) {
        const bySort = pipeline([groupBy([1, 0]), api.Showing([]), reduceBy([1, 0], sumOf(2, 3, 4, 5))]);
        same(inParts('MixFrontFirst', parts), run(bySort, copy(parts.flat())));
      }
    });

    it('and that runs again after its end, from nothing', () => {
      const tokens = streams[0][1]();
      const op = api.MixFrontFirst([]);
      const first = run(op, copy(tokens));
      same(run(api.MixFrontFirst([]), copy(tokens)), first);
    });
  });

  it('gives a stream of nothing nothing', () => {
    expect(run(api.MixFrontFirst([]), [])).toEqual([]);
    expect(run(api.Most([0]), [])).toEqual([]);
  });
});

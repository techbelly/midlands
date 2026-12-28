import type { CompiledLibrary } from '../../../runtime/compile.js';
import type { Font } from '../text/ttf.js';

// A line of text in pixels: each letter's beziers, in a picture of its own, `row` rows down the page.
export interface Line {
  letters: number[][][];
  width: number;
  height: number;
  row: number;
  shown: string;
}

// Text set as lines no wider than `width` pixels, the first `at` (a fraction of a pixel each way) in.
export function setLines(font: Font, text: string, size: number, at: number[], width: number): Line[] {
  const left = 1 + at[0];
  const wide = (s: string) => [...s].reduce((sum, ch) => sum + font.glyphFor(ch).advance * size, 0);
  const rows: string[] = [];
  let row = '';
  for (const word of text.split(/\s+/).filter(Boolean)) {
    const longer = row ? `${row} ${word}` : word;
    if (row && left + wide(longer) + 1.5 > width) (rows.push(row), row = word);
    else row = longer;
  }
  if (row) rows.push(row);
  return rows.map((shown, i) => {
    const down = 1 + at[1] + i * font.lineHeight * size;
    const first = Math.floor(down) - 1;
    const top = down - first;
    const letters: number[][][] = [];
    let pen = left;
    for (const ch of shown) {
      const g = font.glyphFor(ch);
      if (g.beziers.length > 0) letters.push(g.beziers.map((b) => b.map((v, k) => (k % 2 === 0 ? pen + v * size : top + v * size))));
      pen += g.advance * size;
    }
    return { letters, width: Math.ceil(pen + 1.5), height: Math.ceil(top + font.lineHeight * size + 1), row: first, shown };
  });
}

// The knots a letter lies among, across and down: the first of each and how many.
function among(letter: number[][], line: { width: number; height: number }): { x0: number; nx: number; y0: number; ny: number } {
  const span = (c: number, most: number): [number, number] => {
    const cells = letter.flatMap((b) => [b[c], b[c + 2], b[c + 4]]).map((v) => Math.min(Math.max(Math.floor(v), 0), most - 1));
    const lo = Math.min(...cells);
    return [lo, Math.max(...cells) + 2 - lo];
  };
  const [x0, nx] = span(0, line.width), [y0, ny] = span(1, line.height);
  return { x0, nx, y0, ny };
}

// How many directions the rasterizer's derivative must have: the most knots any one letter lies among.
export const directionsFor = (lines: Line[]): number =>
  Math.max(1, ...lines.flatMap((line) => line.letters.map((l) => { const a = among(l, line); return a.nx + a.ny; })));

export interface HintOptions {
  keep: number;
  even: number;
  steps?: number;
}

export interface Hint {
  readonly before: Float64Array;
  readonly coverage: Float64Array;
  readonly slide: Float64Array;
  readonly across: number;
  readonly step: number;
  readonly settled: boolean;
  readonly grey: number;
  readonly away: number;
  readonly wanted: number;
  readonly gradient: Float64Array;
  advance(): void;
  slideTo(knot: number, to: number): void;
  beziers(): number[][];
}

const STRIP = 20;

export const grey = (c: Float64Array): number => c.reduce((sum, v) => sum + v * (1 - v), 0);
export const ink = (c: Float64Array): number => c.reduce((sum, v) => sum + v, 0);

// `library`: the rasterizer's derivative in `directions` directions, at least directionsFor([line]).
export function createHint(library: CompiledLibrary, directions: number, line: Line, opts: HintOptions): Hint {
  const { width, height } = line;
  const { keep, even } = opts;
  const steps = opts.steps ?? 300;
  const nx = width + 1, n = nx + height + 1;
  const slide = new Float64Array(n);
  const momentum = new Float64Array(n), spread = new Float64Array(n);
  let step = 0;
  let coverage = new Float64Array(width * height);
  let gradient = new Float64Array(n);
  let away = 0;
  let uneven = 0;

  const between = (v: number, i: number): [number, number] => {
    const k = Math.min(Math.max(Math.floor(v), 0), (i % 2 === 0 ? width : height) - 1);
    return [(i % 2 === 0 ? 0 : nx) + k, v - k];
  };
  const warped = (b: number[]): number[] => b.map((v, i) => {
    const [k, f] = between(v, i);
    return v + slide[k] * (1 - f) + slide[k + 1] * f;
  });

  const letters = line.letters.map((beziers) => {
    const a = among(beziers, line);
    if (a.nx + a.ny > directions) throw new Error(`a letter among ${a.nx + a.ny} knots wants as many directions, and the library has ${directions}`);
    const knot = [...Array.from({ length: a.nx }, (_, j) => a.x0 + j), ...Array.from({ length: a.ny }, (_, j) => nx + a.y0 + j)];
    const local = (k: number) => (k < nx ? k - a.x0 : a.nx + k - nx - a.y0);
    const moves = beziers.map((b) => {
      const t = new Array<number>(6 * (1 + directions)).fill(0);
      b.forEach((v, i) => {
        const [k, f] = between(v, i);
        t[6 * (local(k) + 1) + i] = 1 - f;
        t[6 * (local(k + 1) + 1) + i] = f;
      });
      return t;
    });
    return { beziers, knot, moves };
  });
  const tokens = (letter: (typeof letters)[number]): number[][] => letter.beziers.map((b, i) => {
    const t = letter.moves[i].slice();
    warped(b).forEach((v, k) => (t[k] = v));
    return t;
  });

  const blurred = (a: Float64Array): Float64Array => {
    const pass = (src: Float64Array, dx: number, dy: number): Float64Array => {
      const out = new Float64Array(width * height);
      for (let y = 0; y < height; y++) {
        for (let x = 0; x < width; x++) {
          let sum = 0;
          for (let k = -1; k <= 1; k++) {
            const xx = x + k * dx, yy = y + k * dy;
            if (xx >= 0 && yy >= 0 && xx < width && yy < height) sum += src[yy * width + xx];
          }
          out[y * width + x] = sum / 3;
        }
      }
      return out;
    };
    return pass(pass(a, 1, 0), 0, 1);
  };

  let far0: Float64Array | null = null;

  function look(): void {
    const each = (spans: number[][], f: (s: number[], at: number) => void) => {
      for (const s of spans) {
        const y = Math.floor(s[1]);
        if (y < 0 || y >= height) continue;
        for (let i = 0; i < s[3]; i++) {
          const x = Math.floor(s[0]) + i;
          if (x >= 0 && x < width) f(s, y * width + x);
        }
      }
    };
    const rasterize = library.api.RasterizeExact;
    const drawn = letters.map((letter) => rasterize().run(tokens(letter)));
    const sum = new Float64Array(width * height);
    for (const spans of drawn) each(spans, (s, at) => (sum[at] += s[2]));
    coverage = sum.map((c) => Math.min(c, 1));
    const far = blurred(coverage);
    far0 ??= far;
    const moved = new Float64Array(width * height);
    away = 0;
    for (let i = 0; i < width * height; i++) {
      moved[i] = far[i] - far0[i];
      away += moved[i] * moved[i];
    }
    const answer = blurred(moved);
    gradient = new Float64Array(n);
    drawn.forEach((spans, l) => {
      const knot = letters[l].knot;
      each(spans, (s, at) => {
        if (sum[at] > 1) return;
        const e = 1 - 2 * coverage[at] + 2 * keep * answer[at];
        for (let j = 0; j < knot.length; j++) {
          const d = s[4 * (j + 1) + 2];
          if (d !== 0) gradient[knot[j]] += e * d;
        }
      });
    });
    uneven = 0;
    for (const [from, to, strip] of [[0, nx, height / STRIP], [nx, n, width / STRIP]]) {
      for (let k = from; k + 1 < to; k++) {
        const apart = slide[k + 1] - slide[k];
        uneven += strip * apart * apart;
        gradient[k] -= 2 * even * strip * apart;
        gradient[k + 1] += 2 * even * strip * apart;
      }
    }
  }

  look();
  const before = coverage;
  return {
    before,
    get coverage() { return coverage; },
    get slide() { return slide; },
    across: nx,
    get step() { return step; },
    get settled() { return step >= steps; },
    get grey() { return grey(coverage); },
    get away() { return away; },
    get wanted() { return grey(coverage) + keep * away + even * uneven; },
    get gradient() { return gradient; },
    advance() {
      step++;
      const rate = 0.04 * Math.max(0.02, 1 - step / steps);
      for (let j = 0; j < n; j++) {
        momentum[j] = 0.9 * momentum[j] + 0.1 * gradient[j];
        spread[j] = 0.999 * spread[j] + 0.001 * gradient[j] * gradient[j];
        slide[j] -= (rate * (momentum[j] / (1 - 0.9 ** step))) / (Math.sqrt(spread[j] / (1 - 0.999 ** step)) + 1e-8);
      }
      look();
    },
    slideTo(knot, to) {
      slide[knot] = to;
      look();
    },
    beziers: () => line.letters.flat().map(warped),
  };
}

import type { Api } from '../../../runtime/cpu/runtime.js';

/** A closed path of cubics as its points: anchor, handle, handle, … back to the first anchor. */
export type Ring = number[][];

export const ringOf = (cubics: number[][]): Ring => cubics.flatMap((c) => [[c[0], c[1]], [c[2], c[3]], [c[4], c[5]]]);
export const cubicsOf = (ring: Ring): number[][] =>
  Array.from({ length: ring.length / 3 }, (_, k) => [0, 1, 2, 3].flatMap((i) => ring[(3 * k + i) % ring.length]));

// `plain` has FlattenCubics and RasterizeExact; `moving` is the same library as its own derivative.
export interface Tools {
  plain: Api;
  moving: Api;
  directions: number;
}

// `worst`: the most a pixel's coverage may differ, 0..1. `shows`: how much of a pixel shows, 0..1.
export interface Options {
  worst: number;
  shows?: (x: number, y: number) => number;
  most?: number;
  reach?: number;
  turns?: number;
}

export interface Simplified {
  ring: Ring;
  tried: number;
  taken: number;
  differs: number;
  worst: number;
}

const PAD = 4;

// A ring of fewer cubics, in pixels, whose picture differs from the path's by no more than opts.worst.
export function simplify(tools: Tools, path: Ring, opts: Options): Simplified {
  const reach = opts.reach ?? 2, turns = opts.turns ?? 40;
  if (2 * (6 * reach + 4) > tools.directions) throw new Error(`a reach of ${reach} cubics frees ${6 * reach + 4} points, which want ${2 * (6 * reach + 4)} directions, and the library has ${tools.directions}`);
  const ox = Math.floor(Math.min(...path.map((p) => p[0]))) - PAD, oy = Math.floor(Math.min(...path.map((p) => p[1]))) - PAD;
  const W = Math.ceil(Math.max(...path.map((p) => p[0]))) - ox + PAD, H = Math.ceil(Math.max(...path.map((p) => p[1]))) - oy + PAD;
  let ring: Ring = path.map(([x, y]) => [x - ox, y - oy]);

  const picture = (spans: number[][]): Float64Array => {
    const c = new Float64Array(W * H);
    for (const s of spans) {
      const y = Math.floor(s[1]);
      if (y < 0 || y >= H) continue;
      for (let i = 0; i < s[3]; i++) {
        const x = Math.floor(s[0]) + i;
        if (x >= 0 && x < W) c[y * W + x] = s[2];
      }
    }
    return c;
  };
  const draw = (r: Ring) => picture(tools.plain.RasterizeExact().run(tools.plain.FlattenCubics().run(cubicsOf(r))));
  const target = draw(ring);
  const shows = new Float64Array(W * H).fill(1);
  if (opts.shows) for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) shows[y * W + x] = opts.shows(x + ox, y + oy);
  if (target.every((v, i) => v * shows[i] < 1 / 255)) return { ring: [], tried: 0, taken: path.length / 3, differs: 0, worst: 0 };
  const squared = (c: Float64Array) => c.reduce((sum, v, i) => sum + (shows[i] * (v - target[i])) ** 2, 0);
  const far = (c: Float64Array) => {
    let differs = 0, worst = 0;
    for (let i = 0; i < c.length; i++) {
      const d = shows[i] * Math.abs(c[i] - target[i]);
      differs += d;
      if (d > worst) worst = d;
    }
    return { differs, worst };
  };
  const round = (r: Ring) => r.reduce((sum, p, i) => sum + Math.hypot(r[(i + 1) % r.length][0] - p[0], r[(i + 1) % r.length][1] - p[1]), 0);

  const without = (r: Ring, k: number): Ring => {
    const n = r.length, at = (i: number) => r[((i % n) + n) % n];
    const A = at(3 * k - 3), h1 = at(3 * k - 2), h2 = at(3 * k - 1), mid = at(3 * k), h3 = at(3 * k + 1), h4 = at(3 * k + 2), B = at(3 * k + 3);
    const along = (...ps: number[][]) => ps.slice(1).reduce((sum, p, i) => sum + Math.hypot(p[0] - ps[i][0], p[1] - ps[i][1]), 0);
    const before = along(A, h1, h2, mid), after = along(mid, h3, h4, B);
    const t = before + after > 1e-9 ? Math.min(0.85, Math.max(0.15, before / (before + after))) : 0.5;
    const chord = Math.hypot(B[0] - A[0], B[1] - A[1]);
    const longer = (P: number[], h: number[], by: number) => {
      const dx = (h[0] - P[0]) / by, dy = (h[1] - P[1]) / by, len = Math.hypot(dx, dy), k = len > chord && len > 0 ? chord / len : 1;
      return [P[0] + dx * k, P[1] + dy * k];
    };
    const rest: Ring = [];
    for (let i = 3 * k + 3; i <= 3 * k - 3 + n; i++) rest.push(at(i));
    return [...rest, longer(A, h1, t), longer(B, h4, 1 - t)];
  };

  const fit = (start: Ring): Ring => {
    let r = start;
    const cubics = r.length / 3;
    const free: number[] = [];
    for (let i = 3 * (cubics - 1 - reach); i <= 3 * (cubics + reach); i++) {
      const g = ((i % r.length) + r.length) % r.length;
      if (!free.includes(g)) free.push(g);
    }
    const local = new Map(free.map((g, f) => [g, f]));
    const n = 2 * free.length, D = tools.directions;
    let error = squared(draw(r)), damp = 1e-2, idle = 0;
    for (let turn = 0; turn < turns && idle < 3; turn++) {
      const tokens = cubicsOf(r).map((c, k) => {
        const t = new Array<number>(8 * (1 + D)).fill(0);
        c.forEach((v, i) => (t[i] = v));
        for (let i = 0; i < 4; i++) {
          const f = local.get((3 * k + i) % r.length);
          if (f !== undefined) for (const xy of [0, 1]) t[8 * (2 * f + xy + 1) + 2 * i + xy] = 1;
        }
        return t;
      });
      const spans = tools.moving.RasterizeExact().run(tools.moving.FlattenCubics().run(tokens));
      const JtJ = Array.from({ length: n }, () => new Float64Array(n)), Jtr = new Float64Array(n);
      for (const s of spans) {
        const y = Math.floor(s[1]);
        if (y < 0 || y >= H) continue;
        const at: number[] = [], d: number[] = [];
        for (let j = 0; j < n; j++) {
          const v = s[4 * (j + 1) + 2];
          if (v !== 0) (at.push(j), d.push(v));
        }
        if (at.length === 0) continue;
        for (let i = 0; i < s[3]; i++) {
          const x = Math.floor(s[0]) + i;
          if (x < 0 || x >= W) continue;
          const seen = shows[y * W + x] ** 2;
          if (seen === 0) continue;
          const wrong = s[2] - target[y * W + x];
          for (let a = 0; a < at.length; a++) {
            Jtr[at[a]] += seen * d[a] * wrong;
            for (let b = 0; b < at.length; b++) JtJ[at[a]][at[b]] += seen * d[a] * d[b];
          }
        }
      }
      let better = false;
      for (let tries = 0; tries < 6 && !better; tries++) {
        const step = solve(JtJ.map((row, i) => Float64Array.from(row, (v, j) => (i === j ? v * (1 + damp) + 1e-9 : v))), Jtr);
        const most = step ? Math.max(...step.map(Math.abs)) : 0, scale = most > 1.5 ? 1.5 / most : 1;
        const tried = step && r.map((p, g) => {
          const f = local.get(g);
          return f === undefined ? p : [p[0] + scale * step[2 * f], p[1] + scale * step[2 * f + 1]];
        });
        const e = tried ? squared(draw(tried)) : Infinity;
        if (tried && e < error) {
          idle = error - e < 1e-4 * error ? idle + 1 : 0;
          (r = tried, error = e, better = true, damp = Math.max(1e-6, damp / 3));
        } else {
          damp *= 4;
        }
      }
      if (!better) break;
    }
    return r;
  };

  const refused = new Set<number[]>();
  const cost = new Map<number[], { about: number[][]; more: number }>();
  let tried = 0, taken = 0, error = 0;
  while (ring.length / 3 > 2) {
    let least = Infinity, at = -1;
    for (let k = 0; k < ring.length / 3; k++) {
      const anchor = ring[3 * k];
      if (refused.has(anchor)) continue;
      const about = [-3, -2, -1, 0, 1, 2, 3].map((i) => ring[(3 * k + i + ring.length) % ring.length]);
      let known = cost.get(anchor);
      if (!known || known.about.some((p, i) => p !== about[i])) cost.set(anchor, known = { about, more: squared(draw(without(ring, k))) - error });
      if (known.more < least) (least = known.more, at = k);
    }
    if (at < 0) break;
    tried++;
    const anchor = ring[3 * at], fitted = fit(without(ring, at)), picture = draw(fitted);
    const near = far(picture).worst <= opts.worst || ring.length / 3 > (opts.most ?? Infinity);
    if (near && round(fitted) <= round(ring) * 1.02 + 1) (ring = fitted, error = squared(picture), taken++);
    else refused.add(anchor);
  }
  return { ring: ring.map(([x, y]) => [x + ox, y + oy]), tried, taken, ...far(draw(ring)) };
}

// A x = -b for a symmetric positive definite A, by Cholesky; null if A is not one.
function solve(A: Float64Array[], b: Float64Array): Float64Array | null {
  const n = b.length;
  const L = Array.from({ length: n }, () => new Float64Array(n));
  for (let i = 0; i < n; i++) {
    for (let j = 0; j <= i; j++) {
      let sum = A[i][j];
      for (let k = 0; k < j; k++) sum -= L[i][k] * L[j][k];
      if (i !== j) L[i][j] = sum / L[j][j];
      else if (sum <= 0) return null;
      else L[i][i] = Math.sqrt(sum);
    }
  }
  const z = new Float64Array(n), x = new Float64Array(n);
  for (let i = 0; i < n; i++) {
    let sum = -b[i];
    for (let k = 0; k < i; k++) sum -= L[i][k] * z[k];
    z[i] = sum / L[i][i];
  }
  for (let i = n - 1; i >= 0; i--) {
    let sum = z[i];
    for (let k = i + 1; k < n; k++) sum -= L[k][i] * x[k];
    x[i] = sum / L[i][i];
  }
  return x;
}

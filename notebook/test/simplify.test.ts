// A filled path made of fewer cubics by the derivative of the rasterizer
// that draws it (src/simplify), and the simpler tigers the tiger page
// offers, which tools/simplify-tiger.ts made with it.
import { describe, expect, it } from 'vitest';
import { compileLibraryFile, read } from '../src/sources.js';
import { cubicsOf, simplify, type Ring } from '../src/simplify/simplify.js';
import { ringsFitted, showing, withRings } from '../src/simplify/svg.js';
import { blankImage } from '../src/vector/spans.js';
import { parseSvg, type Svg } from '../src/vector/svg.js';
import { fitView, paintPaths, tigerPaths } from '../src/vector/tiger.js';

const DIRECTIONS = 32;
const plain = compileLibraryFile('notebook/nl/vector.nl-lib', { target: 'wasm' });
const moving = compileLibraryFile('notebook/nl/vector.nl-lib', { directions: DIRECTIONS, target: 'wasm' });
const tools = { plain: plain.api, moving: moving.api, directions: DIRECTIONS };
const tiger = parseSvg(read('notebook/tiger.svg'), plain.api);
const view = fitView(680, 680);

// A ring's picture, by the plain rasterizer, in a square of `size` pixels.
const coverage = (ring: Ring, size: number): Float64Array => {
  const c = new Float64Array(size * size);
  for (const s of plain.api.RasterizeExact().run(plain.api.FlattenCubics().run(cubicsOf(ring)))) {
    for (let i = 0; i < s[3]; i++) c[Math.floor(s[1]) * size + Math.floor(s[0]) + i] = s[2];
  }
  return c;
};
const apart = (a: Float64Array, b: Float64Array) => a.reduce((most, v, i) => Math.max(most, Math.abs(v - b[i])), 0);

// A circle of n cubics, and a polygon with each side drawn as `pieces` straight cubics.
const circle = (n: number, cx: number, cy: number, r: number): Ring => {
  const k = (4 / 3) * Math.tan(Math.PI / (2 * n)) * r;
  const at = (i: number) => { const a = (2 * Math.PI * i) / n; return { p: [cx + r * Math.cos(a), cy + r * Math.sin(a)], t: [-Math.sin(a), Math.cos(a)] }; };
  return Array.from({ length: n }, (_, i) => {
    const a = at(i), b = at(i + 1);
    return [a.p, [a.p[0] + k * a.t[0], a.p[1] + k * a.t[1]], [b.p[0] - k * b.t[0], b.p[1] - k * b.t[1]]];
  }).flat();
};
const polygon = (corners: number[][], pieces: number): Ring =>
  corners.flatMap((a, i) => {
    const b = corners[(i + 1) % corners.length];
    const on = (t: number) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
    return Array.from({ length: pieces }, (_, j) => [on(j / pieces), on((j + 1 / 3) / pieces), on((j + 2 / 3) / pieces)]).flat();
  });
const SQUARE = [[10.3, 12.7], [48.6, 15.2], [45.1, 51.4], [8.9, 47.8]];

describe('a filled path made of fewer cubics, by the derivative of the rasterizer', () => {
  it('has a derivative for the pipelines it runs', () => {
    expect(moving.unsupported).toEqual([]);
  });

  it('takes away the anchors along a straight side and none of the corners', () => {
    const made = simplify(tools, polygon(SQUARE, 3), { worst: 0.04 });
    expect(made.ring.length / 3).toBe(4);
    expect(apart(coverage(made.ring, 64), coverage(polygon(SQUARE, 1), 64))).toBeLessThan(1e-6);
    const kept = simplify(tools, polygon(SQUARE, 1), { worst: 0.04 });
    expect(kept.ring).toEqual(polygon(SQUARE, 1));
    expect(kept.tried).toBe(4);
  });

  it('draws a circle of eight arcs with four or fewer, within the tolerance', () => {
    const round = circle(8, 40.3, 38.6, 24.2);
    const made = simplify(tools, round, { worst: 0.04 });
    expect(made.ring.length / 3).toBeLessThanOrEqual(4);
    expect(made.worst).toBeLessThanOrEqual(0.04);
    // … which is the picture's own account of it, drawn again here.
    expect(apart(coverage(made.ring, 80), coverage(round, 80))).toBeCloseTo(made.worst, 9);
  });

  it('comes down to a number of cubics when asked, whatever pixels differ by then', () => {
    const made = simplify(tools, polygon(SQUARE, 1), { worst: 0.04, most: 3 });
    expect(made.ring.length / 3).toBe(3);
    expect(made.worst).toBeGreaterThan(0.04);
  });

  // Where a path is covered its outline is free: a point the square
  // sticks out to under something else can go, where in the open it
  // cannot; and a square wholly under is no path.
  it('counts a difference only for as much of the pixel as shows', () => {
    const pointed = polygon([[10.3, 12.7], [44.6, 15.2], [56.3, 33.1], [45.1, 51.4], [8.9, 47.8]], 1);
    expect(simplify(tools, pointed, { worst: 0.04 }).ring.length / 3).toBe(5);
    const under = simplify(tools, pointed, { worst: 0.04, shows: (x) => (x >= 44 ? 0 : 1) });
    expect(under.ring.length / 3).toBe(4);
    expect(under.worst).toBeLessThanOrEqual(0.04);
    expect(simplify(tools, pointed, { worst: 0.04, shows: () => 0 }).ring).toEqual([]);
  });

  it('simplifies a path of the tiger', () => {
    const ring = ringsFitted(tiger, view)[128]!;
    const made = simplify(tools, ring, { worst: 0.04 });
    expect(ring.length / 3).toBe(20);
    expect(made.ring.length / 3).toBeLessThanOrEqual(16);
    expect(made.worst).toBeLessThanOrEqual(0.04);
  });
});

describe('the tiger\'s paths, to and from rings', () => {
  it('fits the paths that are filled, unstroked and one closed outline', () => {
    const rings = ringsFitted(tiger, view);
    expect(rings.filter(Boolean).length).toBe(160);
    rings.forEach((ring, i) => {
      if (ring) expect(tiger.paths[i].stroke, `path ${i}`).toBeNull();
    });
  });

  it('says how much shows through what is painted after', () => {
    const rings = ringsFitted(tiger, view);
    const shows = showing(plain.api, tiger, view, 680, rings);
    const last = rings.map((r, i) => (r ? i : -1)).filter((i) => i >= 0).pop()!;
    // Everything shows outside the picture, and somewhere a path is under another.
    expect(shows[last]!(-50, -50)).toBe(1);
    const seen = rings.flatMap((r, i) => (r ? r.filter((_, k) => k % 3 === 0).map(([x, y]) => shows[i]!(Math.floor(x), Math.floor(y))) : []));
    expect(seen.some((v) => v === 0)).toBe(true);
    expect(seen.some((v) => v === 1)).toBe(true);
  });

  // A ring written into the SVG reads back as the same cubics, to the
  // hundredth of a unit it is written to, with none added to close it.
  it('writes a ring as a path that reads back the same', () => {
    const rings = ringsFitted(tiger, view);
    const written = parseSvg(withRings(read('notebook/tiger.svg'), tiger, view, new Map([[128, rings[128]!], [14, []]])), plain.api);
    expect(written.paths.length).toBe(239);
    const was = tiger.paths[128].cubics, is = written.paths[127].cubics;
    expect(is.length).toBe(was.length);
    is.forEach((c, k) => c.forEach((v, i) => expect(Math.abs(v - was[k][i]), `cubic ${k}`).toBeLessThan(0.011)));
    expect(written.paths[13].cubics).toEqual(tiger.paths[13].cubics);
    expect(written.paths[14].cubics).toEqual(tiger.paths[15].cubics);
  });
});

describe('the simpler tigers the page offers', () => {
  const cubics = (s: Svg) => s.paths.reduce((n, p) => n + p.cubics.length, 0);
  const picture = (s: Svg) => {
    const img = blankImage(680, 680);
    paintPaths(img, plain.api, tigerPaths(s, view, plain.api, 680, 680), 'RasterizeExact');
    return img.data;
  };
  const drawn = picture(tiger);
  const differs = (s: Svg) => {
    const p = picture(s);
    let most = 0, sum = 0;
    for (let i = 0; i < p.length; i++) {
      const d = Math.abs(p[i] - drawn[i]);
      if (d > most) most = d;
      sum += d;
    }
    return { most, mean: sum / (680 * 680) };
  };
  const simpler = ['within-04', 'within-25', 'half'].map((name) => parseSvg(read(`notebook/tiger-${name}.svg`), plain.api));

  it('are the tiger less two paths that show nowhere, each of fewer cubics than the last', () => {
    for (const s of simpler) expect(s.paths.length).toBe(238);
    const counts = [tiger, ...simpler].map(cubics);
    expect(counts[0]).toBe(2197);
    for (let i = 1; i < counts.length; i++) expect(counts[i]).toBeLessThan(counts[i - 1]);
    expect(counts[1]).toBeLessThan(0.9 * counts[0]);
    expect(counts[3]).toBeLessThan(0.7 * counts[0]);
  });

  it('leave the stroked paths as they were drawn', () => {
    const stroked = (s: Svg) => s.paths.filter((p) => p.stroke).map((p) => p.cubics);
    for (const s of simpler) expect(stroked(s)).toEqual(stroked(tiger));
  });

  // The whole tiger, painted at the size it was simplified for. The first
  // is the tiger to within a few pixels' faint difference; the last is not,
  // and is not meant to be.
  it('are the picture as nearly as each was asked to be', () => {
    const [near, nearish, half] = simpler.map(differs);
    expect(near.most).toBeLessThanOrEqual(40);
    expect(near.mean).toBeLessThan(0.05);
    expect(nearish.mean).toBeLessThan(0.6);
    expect(nearish.mean).toBeGreaterThan(near.mean);
    expect(half.mean).toBeGreaterThan(nearish.mean);
    expect(half.mean).toBeLessThan(15);
  });
});

// Between an SVG's paths and the rings simplify.ts works on (no DOM, no
// files): which paths can be simplified, where they are in pixels, and the
// SVG written again with some of its paths replaced.

import type { Api } from '../../../umgeni/src/cpu/runtime.js';
import type { Svg } from '../vector/svg.js';
import { tigerPaths } from '../vector/tiger.js';
import { ringOf, type Ring } from './simplify.js';

type Matrix = readonly number[]; // [a, b, c, d, e, f]: x' = a x + c y + e, y' = b x + d y + f
const apply = (m: Matrix, [x, y]: number[]): number[] => [m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5]];
const after = (m: Matrix, n: Matrix): number[] => [
  m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1],
  m[0] * n[2] + m[2] * n[3], m[1] * n[2] + m[3] * n[3],
  m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5],
];
const undo = (m: Matrix): number[] => {
  const det = m[0] * m[3] - m[1] * m[2];
  return [m[3] / det, -m[1] / det, -m[2] / det, m[0] / det, (m[2] * m[5] - m[3] * m[4]) / det, (m[1] * m[4] - m[0] * m[5]) / det];
};

// Each path that is a picture of its outline and nothing else, as a ring
// in the view's pixels: filled, not stroked (a stroke is another picture
// of the same outline, which fitting the fill does not hold), and one
// closed subpath (so every cubic of the ring is one that was drawn). The
// others are null.
export function ringsFitted(svg: Svg, view: Matrix): (Ring | null)[] {
  const m = after(view, svg.matrix);
  return svg.paths.map((p) => {
    const closed = p.subpaths.length === 1 && p.subpaths[0].length === p.cubics.length;
    const joined = p.cubics.every((c, k) => { const next = p.cubics[(k + 1) % p.cubics.length]; return c[6] === next[0] && c[7] === next[1]; });
    return p.fill && !p.stroke && p.cubics.length > 2 && closed && joined ? ringOf(p.cubics).map((q) => apply(m, q)) : null;
  });
}

// For each ring, how much of each pixel shows through everything painted
// after that path's fill, in a picture `size` pixels square: 1 where nothing
// is, 0 under anything opaque. (Outside the picture everything shows: what
// is there can be brought into view.) The paths are gone through last to
// first, each shape painted taking its coverage of what shows through it.
export function showing(api: Api, svg: Svg, view: Matrix, size: number, rings: (Ring | null)[]): (((x: number, y: number) => number) | null)[] {
  const through = new Float64Array(size * size).fill(1);
  const cover = (beziers: number[][]) => {
    for (const s of api.RasterizeExact().run(beziers)) {
      const y = Math.floor(s[1]);
      if (y < 0 || y >= size) continue;
      for (let i = 0; i < s[3]; i++) {
        const x = Math.floor(s[0]) + i;
        if (x >= 0 && x < size) through[y * size + x] *= 1 - Math.min(1, s[2]);
      }
    }
  };
  const shows: (((x: number, y: number) => number) | null)[] = svg.paths.map(() => null);
  for (let i = svg.paths.length - 1; i >= 0; i--) {
    // The page's own front half, a path at a time: its fill, then its stroke.
    const painted = tigerPaths({ matrix: svg.matrix, paths: [svg.paths[i]] }, [...view], api, size, size);
    const ring = rings[i];
    if (ring) {
      // What shows through now is what this path's fill is seen through:
      // kept for the pixels about the ring.
      const x0 = Math.floor(Math.min(...ring.map((p) => p[0]))) - 8, y0 = Math.floor(Math.min(...ring.map((p) => p[1]))) - 8;
      const w = Math.ceil(Math.max(...ring.map((p) => p[0]))) + 8 - x0, h = Math.ceil(Math.max(...ring.map((p) => p[1]))) + 8 - y0;
      const kept = new Float64Array(w * h).fill(1);
      for (let y = Math.max(0, y0); y < Math.min(size, y0 + h); y++) {
        for (let x = Math.max(0, x0); x < Math.min(size, x0 + w); x++) kept[(y - y0) * w + (x - x0)] = through[y * size + x];
      }
      shows[i] = (x, y) => (x < x0 || y < y0 || x >= x0 + w || y >= y0 + h ? 1 : kept[(y - y0) * w + (x - x0)]);
    }
    for (const shape of painted.reverse()) cover(shape.beziers);
  }
  return shows;
}

// The SVG's text with the paths numbered in `rings` drawn by those rings
// instead (given in the view's pixels, written in the SVG's own
// coordinates to a hundredth of a unit), and those whose ring is empty
// left out. Everything else is as it was. A
// ring is written as the tiger's own paths are, each cubic from where the
// last ended (c), but for its last, which is written to end where the path
// began to the digit (C): so that Z, which closes with a line when the pen
// is anywhere else, has nothing to add.
export function withRings(source: string, svg: Svg, view: Matrix, rings: Map<number, Ring>): string {
  const back = undo(after(view, svg.matrix));
  const hundredths = (p: number[]) => apply(back, p).map((v) => Math.round(v * 100));
  const digits = (h: number) => `${h < 0 ? '-' : ''}${String(Math.abs(h) / 100).replace(/^0\./, '.')}`;
  // Numbers packed as SVG allows: a minus sign is separator enough.
  const pack = (hs: number[]) => hs.map(digits).reduce((text, n) => text + (text === '' || n.startsWith('-') ? '' : ',') + n, '');
  let path = -1;
  // The same reading as parseSvg's: a <g> holding one <path> with a d.
  return source.replace(/<g\b([^>]*)>\s*<path\b([^>]*?)\/>\s*<\/g>/gs, (whole, _g: string, p: string) => {
    if (!/\bd\s*=\s*"[^"]*"/.test(p)) return whole;
    const ring = rings.get(++path);
    if (!ring) return whole;
    if (ring.length === 0) return ''; // a path that shows nowhere
    const at = ring.map(hundredths), start = at[0];
    let d = `M${pack(start)}`;
    for (let k = 0; k < at.length; k += 3) {
      const from = at[k], last = k + 3 === at.length;
      d += last
        ? `C${pack([...at[k + 1], ...at[k + 2], ...start])}`
        : `c${pack([at[k + 1], at[k + 2], at[k + 3]].flatMap(([x, y]) => [x - from[0], y - from[1]]))}`;
    }
    return whole.replace(/\bd\s*=\s*"[^"]*"/, `d="${d}z"`);
  });
}

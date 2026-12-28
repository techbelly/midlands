import { pathBatch, type PathBatch } from '../../../runtime/gpu/present.js';
import type { Api } from './draw.js';
import { hexRGB, paintSpans, type ImgLike, type RGB } from './spans.js';
import type { Cubic, Svg } from './svg.js';

// Fit the tiger's 900×900 viewBox into W×H.
export function fitView(W: number, H: number): number[] {
  const s = Math.min(W, H) / 900;
  return [s, 0, 0, s, (W - 900 * s) / 2, (H - 900 * s) / 2];
}

const SVG_JOIN = 4;
const SVG_CAP = 0;

const joins = new WeakMap<Cubic[][], { parts: number[][][]; all: number[][] }>();
// A path's stroke outline under the view: the same array while each subpath's outline is the same.
function stroke(nile: Api, tiger: Svg, view: number[], w: number, minStroke: number, subpaths: Cubic[][]) {
  const parts = subpaths.map((sub) => nile.SvgStroke({ V: view, R: tiger.matrix, w, minw: minStroke, l: SVG_JOIN, c: SVG_CAP }).run(sub));
  const last = joins.get(subpaths);
  if (last && parts.length === last.parts.length && parts.every((p, i) => p === last.parts[i])) return last.all;
  const all = parts.flat();
  joins.set(subpaths, { parts, all });
  return all;
}

export interface TigerPath {
  beziers: number[][];
  color: RGB;
}

// Each path's fill and stroke as clipped beziers and a colour, in drawing order.
export function tigerPaths(
  tiger: Svg,
  view: number[],
  nile: Api,
  clipW: number,
  clipH: number,
  minStroke = 0.75,
): TigerPath[] {
  const clip = { min: [0, 0], max: [clipW, clipH] };
  const paths: TigerPath[] = [];
  const push = (beziers: number[][], hex: string) => {
    if (beziers.length > 0) paths.push({ beziers, color: hexRGB(hex) });
  };
  for (const path of tiger.paths) {
    if (path.fill) push(nile.SvgFillBeziers({ V: view, R: tiger.matrix, ...clip }).run(path.cubics), path.fill);
    if (path.stroke) {
      const outline = stroke(nile, tiger, view, path.strokeWidth, minStroke, path.subpaths);
      push(nile.ClipBeziers(clip).run(outline), path.stroke);
    }
  }
  return paths;
}

// Rasterize each path and composite its spans, in order, by the pipeline `rasterize` names.
export function paintPaths(img: ImgLike, nile: Api, paths: TigerPath[], rasterize = 'RasterizeParallel'): void {
  for (const p of paths) paintSpans(img, nile, nile[rasterize]().run(p.beziers), p.color);
}

export function toBatches(paths: TigerPath[]): PathBatch[] {
  return paths.map(({ beziers, color }) => pathBatch(beziers, color));
}

export function drawTiger(img: ImgLike, tiger: Svg, view: number[], nile: Api, minStroke = 0.75): void {
  paintPaths(img, nile, tigerPaths(tiger, view, nile, img.width, img.height, minStroke));
}

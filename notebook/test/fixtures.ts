import { readFileSync } from 'node:fs';
import { parseTrueType, type Font } from '../src/text/ttf.js';

const fonts = new Map<string, Font>();
const font = (file: string): Font => {
  let f = fonts.get(file);
  if (!f) fonts.set(file, (f = parseTrueType(readFileSync(new URL(`../fonts/${file}`, import.meta.url)))));
  return f;
};
export const sourceSerif = (): Font => font('SourceSerif4.ttf');
export const twemoji = (): Font => font('Twemoji.Mozilla.ttf');

// A straight segment as a flat bezier.
export const segment = (x0: number, y0: number, x1: number, y1: number): number[] => [x0, y0, (x0 + x1) / 2, (y0 + y1) / 2, x1, y1];
export const square = (x0: number, y0: number, x1: number, y1: number, cw = true): number[][] => {
  const pts = cw ? [[x0, y0], [x1, y0], [x1, y1], [x0, y1]] : [[x0, y0], [x0, y1], [x1, y1], [x1, y0]];
  return pts.map((p, i) => segment(p[0], p[1], pts[(i + 1) % 4][0], pts[(i + 1) % 4][1]));
};

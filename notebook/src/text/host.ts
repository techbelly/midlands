// The host side of the text pipeline: string to GlyphBezier tokens in, CoverageSpans to coverage out.

import type { CompiledLibrary } from '../../../runtime/compile.js';
import { run, type Api, type Op, type Token } from '../../../runtime/cpu/runtime.js';
import { glyphFor as stubGlyph, type Glyph, type Rgba } from './stubfont.js';

export type GlyphSource = (ch: string) => Glyph;

interface FallbackFont {
  glyphFor: GlyphSource;
  has(ch: string): boolean;
  ascent: number;
}
// Each character from the first font that has it, moved onto the first font's baseline.
export function fallback(...fonts: FallbackFont[]): GlyphSource {
  const base = fonts[0].ascent;
  return (ch) => {
    const font = fonts.find((f) => f.has(ch)) ?? fonts[0];
    const g = font.glyphFor(ch);
    const dy = base - font.ascent;
    if (dy === 0) return g;
    return { ...g, beziers: g.beziers.map(([ax, ay, bx, by, cx, cy]) => [ax, ay + dy, bx, by + dy, cx, cy + dy]) };
  };
}

// The text as GlyphBezier tokens, one for each outline bezier; a space or a break is one zero-area bezier.
export const textTokens = (nile: Api, text: string, glyphFor: GlyphSource = stubGlyph): Token[] =>
  glyphTokens(nile, text, glyphFor).tokens;

// Every glyph's beziers laid out, transformed and clipped, as the rasterizers take them.
export const textBeziers = (nile: Api, text: string, params: TextSpansParams, glyphFor?: GlyphSource): Token[] =>
  nile.TextBeziers(params).run(textTokens(nile, text, glyphFor));

const IGNORABLE = /[\u200D\uFE0E\uFE0F]/u;

// The tokens, and each token's colour (null: the text's own colour).
export function glyphTokens(nile: Api, text: string, glyphFor: GlyphSource = stubGlyph): { tokens: Token[]; colors: (Rgba | null)[] } {
  const { GlyphBezier } = nile.types;
  const [Z, ADV, FIRST, KIND, REST] = ['Z', 'adv', 'first', 'kind', 'rest'].map(GlyphBezier.at);
  const token = (z: readonly number[], adv: number, first: number, kind: number): Token => {
    const t: Token = new Array(GlyphBezier.width);
    for (let i = 0; i < 6; i++) t[Z + i] = z[i];
    t[ADV] = adv;
    t[FIRST] = first;
    t[KIND] = kind;
    t[REST] = 0;
    return t;
  };
  const tokens: Token[] = [];
  const colors: (Rgba | null)[] = [];
  for (const ch of text) {
    if (IGNORABLE.test(ch)) continue;
    const kind = ch === '\n' ? 2 : /\s/.test(ch) ? 1 : 0;
    const glyph = kind === 2 ? { advance: 0, beziers: [] } : glyphFor(ch);
    if (glyph.beziers.length === 0) {
      tokens.push(token([0, 0, 0, 0, 0, 0], glyph.advance, 1, kind));
      colors.push(null);
      continue;
    }
    glyph.beziers.forEach((b, i) => {
      tokens.push(token(b, glyph.advance, i === 0 ? 1 : 0, kind));
      colors.push(glyph.colors?.[i] ?? null);
    });
  }
  return { tokens, colors };
}

// Consecutive beziers of one colour (null: the text colour), laid out in em units, not yet transformed.
export interface ColorRun {
  color: Rgba | null;
  beziers: Token[];
}

export function colorRuns(nile: Api, layout: Op, text: string, glyphFor?: GlyphSource): ColorRun[] {
  const { tokens, colors } = glyphTokens(nile, text, glyphFor);
  const placed = run(layout, tokens);
  if (placed.length !== tokens.length) throw new Error('layout must place each token exactly once');
  const runs: ColorRun[] = [];
  const same = (a: Rgba | null, b: Rgba | null) => a === b || (a !== null && b !== null && a.every((x, i) => x === b[i]));
  placed.forEach((b, i) => {
    const last = runs[runs.length - 1];
    if (last && same(last.color, colors[i])) last.beziers.push(b);
    else runs.push({ color: colors[i], beziers: [b] });
  });
  return runs;
}

// In pixels (`size` is the pixel size of one em), but for `lineHeight`, which is in em.
export interface RenderOptions {
  size: number;
  width: number;
  height: number;
  margin?: number;
  lineHeight?: number;
  glyphs?: GlyphSource;
}

// TextSpans' parameters: w and lh are in em, M maps em to pixels, min and max are the clip rectangle.
export type TextSpansParams = {
  w: number;
  lh: number;
  M: number[];
  min: number[];
  max: number[];
};

export function textSpansParams(opts: RenderOptions): TextSpansParams {
  const margin = opts.margin ?? 4;
  const { size, width, height } = opts;
  return {
    w: (width - 2 * margin) / size,
    lh: opts.lineHeight ?? 1.15,
    M: [size, 0, 0, size, margin, margin],
    min: [0, 0],
    max: [width, height],
  };
}

export interface Driven {
  spans: number[][];
  rasterMs: number;
}

export function renderText(library: CompiledLibrary, text: string, opts: RenderOptions): Driven {
  const nile = library.api;
  if (!nile.TextSpans) throw new Error('TextSpans did not compile');
  const op = nile.TextSpans(textSpansParams(opts));
  const spans: number[][] = [];
  op.setEmit((t) => spans.push(t));
  const tokens = textTokens(nile, text, opts.glyphs);
  const t0 = performance.now();
  for (const t of tokens) op.push(t);
  op.end();
  return { spans, rasterMs: performance.now() - t0 };
}

// Accumulate spans into a scalar coverage buffer (row-major, 0..1).
export function paintCoverage(spans: number[][], width: number, height: number): Float64Array {
  const buf = new Float64Array(width * height);
  for (const [x, y, c, l] of spans) {
    const cov = Math.min(1, Math.abs(c));
    if (cov === 0) continue;
    const yi = Math.floor(y);
    if (yi < 0 || yi >= height) continue;
    const x0 = Math.floor(x);
    const len = Math.round(l);
    for (let i = 0; i < len; i++) {
      const xi = x0 + i;
      if (xi < 0 || xi >= width) continue;
      buf[yi * width + xi] = Math.min(1, buf[yi * width + xi] + cov);
    }
  }
  return buf;
}

export function asciiArt(buf: Float64Array, width: number, height: number): string {
  const rows: string[] = [];
  for (let y = 0; y < height; y++) {
    let row = '';
    for (let x = 0; x < width; x++) {
      const c = buf[y * width + x];
      row += c > 0.6 ? '#' : c > 0.15 ? '+' : '.';
    }
    rows.push(row);
  }
  return rows.join('\n');
}

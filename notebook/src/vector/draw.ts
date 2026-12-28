import type { Api } from '../../../runtime/cpu/runtime.js';
import type { Cubic } from './svg.js';

export type { Api } from '../../../runtime/cpu/runtime.js';

/** An affine matrix as Cairo and gezira write it: (a, b, c, d, e, f). */
export type Matrix = readonly [number, number, number, number, number, number];
export const IDENTITY: Matrix = [1, 0, 0, 1, 0, 0];

// A stroke's outline as flat beziers, to be filled together; `join` is gezira's l and `cap` its c.
export function strokeOutline(nile: Api, m: readonly number[], w: number, join: number, cap: number, subpaths: Cubic[][]): number[][] {
  return subpaths.flatMap((sub) => nile.StrokeOutline({ M: m, w, l: join, c: cap }).run(sub));
}

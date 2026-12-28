// One of a pass's bindings, in binding order: the host supplies a buffer per role; type is WGSL.
export interface Binding {
  name: string;
  role: 'meta' | 'input' | 'params' | 'grid' | 'overflow' | 'sink';
  access: 'uniform' | 'read' | 'read_write';
  type: string;
}

// over: one thread for each token, or for each segment of the major key.
export interface Pass {
  name: string;
  wgsl: string;
  bindings: Binding[];
  over: 'tokens' | 'segments';
}

// extent is the buckets for each GroupBy key, major first; a grid is cells × 4 bytes of i32.
export interface Plan {
  name: string;
  passes: Pass[];
  inputWidth: number;
  paramWidth: number;
  extent: number[];
  cells: number;
  grids: string[];
}

// The same plan for a grid of another extent: only how many keys there are is fixed.
export const sized = (plan: Plan, extent: number[]): Plan => {
  if (extent.length !== plan.extent.length) throw new Error(`'${plan.name}' has a grid of ${plan.extent.length} keys, given ${extent.length} extents`);
  return { ...plan, extent, cells: extent.reduce((a, b) => a * b, 1) };
};

export const META_BYTES = 32;
export const WORKGROUP_SIZE = 64;

// Part of a grid: segments [segBase, segEnd) of the major key, [minBase, minEnd) of the minor.
export interface Band {
  segBase: number;
  segEnd: number;
  minBase: number;
  minEnd: number;
}
export const wholeGrid = (extent: number[]): Band => ({ segBase: 0, segEnd: extent[0], minBase: 0, minEnd: extent[1] ?? 1 });
export const bandSegments = (b: Band): number => b.segEnd - b.segBase;
// The uniform every pass reads (META), as its words.
export const metaWords = (n: number, extent: number[], band: Band): Uint32Array<ArrayBuffer> =>
  new Uint32Array([n, extent[0], extent[1] ?? 1, band.segBase, band.segEnd, band.minBase, band.minEnd, 0]);

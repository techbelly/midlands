// A plan: a fused pipeline as passes for the GPU, as the compiler writes it
// (umgeni/src/Umgeni/Gpu/Lower.elm says how, and what it refuses). This is what
// a host needs to know to run one: its shape, the uniform every pass reads,
// and the part of the grid a run works on.

// A pass's bindings, in binding order. The host supplies a buffer per role;
// the shader declares each from the same list (execute.ts builds the bind
// group layouts from it too, so the two cannot disagree).
export interface Binding {
  name: string;
  role: 'meta' | 'input' | 'params' | 'grid' | 'overflow' | 'sink';
  access: 'uniform' | 'read' | 'read_write';
  type: string; // WGSL
}

export interface Pass {
  name: string;
  wgsl: string;
  bindings: Binding[];
  over: 'tokens' | 'segments'; // dispatch: one thread per token, or per major-key bucket
}

export interface Plan {
  name: string;
  passes: Pass[];
  inputWidth: number;
  paramWidth: number;
  extent: number[]; // buckets per GroupBy key, major first
  cells: number;
  grids: string[]; // grid buffers: cells × 4 bytes of i32 each
}

// The same plan for a grid of another extent. The WGSL reads the extent
// from META, so a plan made once (when a page is built, say) serves any
// size: only how many keys there are is fixed.
export const sized = (plan: Plan, extent: number[]): Plan => {
  if (extent.length !== plan.extent.length) throw new Error(`'${plan.name}' has a grid of ${plan.extent.length} keys, given ${extent.length} extents`);
  return { ...plan, extent, cells: extent.reduce((a, b) => a * b, 1) };
};

// Every pass reads the same uniform: the token count, the grid's extents, and
// the band it works on (segments segBase…segEnd, minor keys minBase…minEnd),
// so a host can bound a pass to a path's bounding box.
//   struct Meta { n, major, minor, segBase, segEnd, minBase, minEnd, pad : u32 }
export const META_BYTES = 32;
// Threads to a workgroup, as the passes declare.
export const WORKGROUP_SIZE = 64;

// The part of the grid a run works on: segments [segBase, segEnd) of the
// major key, [minBase, minEnd) of the minor. A segments pass runs one thread
// per segment of its band.
export interface Band {
  segBase: number;
  segEnd: number;
  minBase: number;
  minEnd: number;
}
export const wholeGrid = (extent: number[]): Band => ({ segBase: 0, segEnd: extent[0], minBase: 0, minEnd: extent[1] ?? 1 });
export const bandSegments = (b: Band): number => b.segEnd - b.segBase;
// The uniform's words, as Meta lays them out.
export const metaWords = (n: number, extent: number[], band: Band): Uint32Array<ArrayBuffer> =>
  new Uint32Array([n, extent[0], extent[1] ?? 1, band.segBase, band.segEnd, band.minBase, band.minEnd, 0]);

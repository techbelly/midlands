declare module '*.nl-lib' {
  import type { Api } from '../../runtime/cpu/runtime.js';
  import type { Plan } from '../../runtime/gpu/plan.js';
  export const nile: Api;
  export const nileWasm: Api;
  export const compileMs: number;
  export const sources: string[];
  export const RasterizePixelsPlan: Plan;
  export const RasterizePixelsExactPlan: Plan;
  export const RasterizePixelsEvenOddPlan: Plan;
}
declare module '*.nl' {
  const source: string;
  export default source;
}
declare module '*.svg' {
  const source: string;
  export default source;
}
declare module '*.ttf' {
  const bytes: Uint8Array;
  export default bytes;
}

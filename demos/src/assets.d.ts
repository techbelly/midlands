// What the demo bundles import as data (demos/tools/build.mjs loaders):
// Nile source and SVG as text, fonts as bytes, and Nile libraries compiled
// (demos/tools/nile-plugin.ts).
declare module '*.nl-lib' {
  import type { Api } from '../../umgeni/src/cpu/runtime.js';
  import type { Plan } from '../../umgeni/src/gpu/plan.js';
  export const nile: Api;
  export const nileWasm: Api; // the same library, its pipelines compiled to WebAssembly
  export const compileMs: number;
  export const sources: string[]; // the library's Nile, in manifest order
  // One <Name>Plan per pipeline the GPU takes; only those the pages use are declared.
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

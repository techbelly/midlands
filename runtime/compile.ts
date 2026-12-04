// A Nile library compiled, as a host uses it. The compiler is the Elm
// program in umgeni/ (umgeni/src/Umgeni/Compile.elm says what it does, stage by
// stage); this asks it for the generated JavaScript and makes of that the
// library's processes, on the runtime in cpu/.
//
// Every stage's result comes back as plain data beside the code: the syntax
// trees, the IR, what was refused and why.

import { ask } from '../umgeni/umgeni.mjs';
import type { ModuleIR } from './ir.js';
import * as rt from './cpu/runtime.js';
import type { Plan } from './gpu/plan.js';
import { nileSource, pipelinesSource, sugarSource, syntaxSource, valuesSource } from './equations/source.js';

// The equations that say what Nile means: the compiler reads them as text.
const mooi = { syntax: syntaxSource, values: valuesSource, nile: nileSource, sugar: sugarSource, pipelines: pipelinesSource };

export interface CompileOptions {
  /** 'wasm': WebAssembly where the compiler can, JavaScript for the rest.
   *  The output is the same to the last bit. Default 'js'. */
  target?: 'js' | 'wasm';
  /** Compile the library as its own derivative in this many directions:
   *  every token is 1 + directions times as wide, its values and then each
   *  direction's derivatives. Processes that have no derivative are listed
   *  as unsupported. With target 'wasm', kernels whose tokens are more
   *  than 1,000 numbers wide stay in JavaScript. Default: none. */
  directions?: number;
  /** The passes, each on unless said otherwise: fusion of a pipeline's
   *  kernels; folding, sharing and pruning of scalar code; tail feeds. */
  fuse?: boolean;
  cse?: boolean;
  tail?: boolean;
  /** Conditions as `a < b`, not by way of 1 and 0. Default true. */
  boolCond?: boolean;
  /** Count the IR operations done as the code runs (library.ops). */
  countOps?: boolean;
}

// Where the last stage of a pipeline lowered to the GPU puts what it emits:
// summed into a coverage image (a pixel a token, or a span a token), or
// appended to a buffer of tokens so wide.
export type SinkName = 'coverage' | 'spans' | { appended: number };

export type LoweredTexture = { ok: true; wgsl: string } | { ok: false; reason: string };

// A pipeline the GPU lowering refused, with the reason.
export class LowerError extends Error {}

export interface CompiledLibrary {
  /** The library as a host uses it: nile.SvgFill({ … }).run(tokens), nile.types.Point. */
  api: rt.Api;
  /** The generated JavaScript, to be read. */
  source: string;
  /** Processes with process-typed parameters: instantiated at each use. */
  templates: string[];
  /** Processes that did not compile, with reasons. */
  unsupported: { name: string; reason: string }[];
  ir: ModuleIR;
  /** A syntax tree for each source. */
  modules: { decls: unknown[] }[];
  /** How many IR operations have been done (when compiled with countOps). */
  ops?: () => number;
  /** One of the library's fused pipelines as passes for the GPU, its grid
   *  of this extent; a LowerError says why if it cannot be. */
  lower(process: string, extent: number[], sink: SinkName, stackCap?: number): Plan;
  /** Several at once (the library is compiled once for them all): each a
   *  plan, or the reason it was refused. */
  lowerEach(pipelines: Lowering[]): Lowered[];
  /** One of its processes as a WGSL function from a point to a colour. */
  texture(process: string): LoweredTexture;
  textures(processes: string[]): LoweredTexture[];
}

// A pipeline to lower: its name, how many values each key of its grid has
// (major first), where its output goes, and how many tokens a thread may
// have waiting (128 if not said).
export interface Lowering {
  process: string;
  extent: number[];
  sink: SinkName;
  stackCap?: number;
}
export type Lowered = { plan: Plan } | { refused: string };

export function compileLibrary(sources: string[], options: CompileOptions = {}): CompiledLibrary {
  const compiled = ask({ task: 'compile', sources, mooi, options });
  // The generated record: each process's factory by name, and under symbols
  // its token layouts, host-process slots and (with countOps) its counter.
  const R = new Function('rt', `return (${compiled.source})(rt);`)(rt) as Record<string, rt.Factory>;
  return {
    ...compiled,
    api: rt.api(R),
    ops: rt.opsCounter(R),
    lower(process, extent, sink, stackCap) {
      const [lowered] = this.lowerEach([{ process, extent, sink, ...(stackCap === undefined ? {} : { stackCap }) }]);
      if ('refused' in lowered) throw new LowerError(lowered.refused);
      return lowered.plan;
    },
    lowerEach: (pipelines) => ask({ task: 'lower', sources, mooi, options, pipelines }),
    texture(process) {
      return this.textures([process])[0];
    },
    textures: (processes) => ask({ task: 'textures', sources, mooi, options, processes }),
  };
}

// Convenience: instantiate one process and drive it via a Streamer.
export function makeStreamer(library: CompiledLibrary, name: string, params: rt.Params = []): rt.Streamer {
  if (!(name in library.api)) throw new Error(`no process named '${name}' (unsupported? ${library.unsupported.map((u) => u.name).join(', ') || 'none'})`);
  return rt.streamer(library.api[name](params));
}

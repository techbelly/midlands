import { ask } from '../umgeni/umgeni.mjs';
import type { ModuleIR } from './ir.js';
import * as rt from './cpu/runtime.js';
import type { Plan } from './gpu/plan.js';
import { nileSource, pipelinesSource, sugarSource, syntaxSource, valuesSource } from './equations/source.js';

const mooi = { syntax: syntaxSource, values: valuesSource, nile: nileSource, sugar: sugarSource, pipelines: pipelinesSource };

// directions: compile the library as its own derivative in this many directions.
export interface CompileOptions {
  target?: 'js' | 'wasm';
  directions?: number;
  fuse?: boolean;
  cse?: boolean;
  tail?: boolean;
  boolCond?: boolean;
  countOps?: boolean;
}

// Where a pipeline lowered to the GPU puts its output; appended is the width of a token.
export type SinkName = 'coverage' | 'spans' | { appended: number };

export type LoweredTexture = { ok: true; wgsl: string } | { ok: false; reason: string };

export class LowerError extends Error {}

// lower throws a LowerError if refused; texture gives a WGSL function from a point to a colour.
export interface CompiledLibrary {
  api: rt.Api;
  source: string;
  templates: string[];
  unsupported: { name: string; reason: string }[];
  ir: ModuleIR;
  modules: { decls: unknown[] }[];
  ops?: () => number;
  lower(process: string, extent: number[], sink: SinkName, stackCap?: number): Plan;
  lowerEach(pipelines: Lowering[]): Lowered[];
  texture(process: string): LoweredTexture;
  textures(processes: string[]): LoweredTexture[];
}

// A pipeline to lower: extent is how many values each key of its grid has, major first.
export interface Lowering {
  process: string;
  extent: number[];
  sink: SinkName;
  stackCap?: number;
}
export type Lowered = { plan: Plan } | { refused: string };

export function compileLibrary(sources: string[], options: CompileOptions = {}): CompiledLibrary {
  const compiled = ask({ task: 'compile', sources, mooi, options });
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

export function makeStreamer(library: CompiledLibrary, name: string, params: rt.Params = []): rt.Streamer {
  if (!(name in library.api)) throw new Error(`no process named '${name}' (unsupported? ${library.unsupported.map((u) => u.name).join(', ') || 'none'})`);
  return rt.streamer(library.api[name](params));
}

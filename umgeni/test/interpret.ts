import { readFileSync } from 'node:fs';
import type { Op, Token } from '../../runtime/cpu/runtime.js';
// @ts-ignore: a plain JavaScript module, with no types of its own
import { ask as askElm } from '../umgeni.mjs';

const ask = askElm as (request: object) => unknown;
const equations = (name: string) => readFileSync(new URL(`../meaning/${name}.mooi`, import.meta.url), 'utf8');
const mooi = Object.fromEntries(['syntax', 'values', 'nile', 'sugar', 'pipelines', 'streams'].map((name) => [name, equations(name)]));

export interface Kernel {
  name: string;
  paramWidth: number;
  inputWidth: number;
  outputWidth: number;
}

// A kernel to run: its parameters and a stream for it; `by: 'streams'` runs it by streams.mooi.
export interface Run {
  process: string;
  params?: Token;
  input: Token[];
  by?: 'streams';
}

// What a kernel made of a stream, and the most tokens ever waiting, fed back and not yet taken.
export interface Ran {
  output: Token[];
  waiting: number;
}

export interface Interpreter {
  /** The program's kernels; with `all`, those with a ⇒ mid-stream and the generators too. */
  kernels(all?: boolean): Kernel[];
  /** Many runs in one asking. A run that cannot be made throws, saying why. */
  runs(list: Run[]): Ran[];
  run(process: string, params: Token, input: Token[]): Token[];
  /** A kernel's output, with streams.mooi saying how the tokens follow one another. */
  byStreams(process: string, params: Token, input: Token[]): Token[];
  /** A kernel as an Op for the runtime's pipelines: it runs when its stream ends. */
  op(process: string, params?: Token): Op;
}

// The interpreter of a library; with `directions`, on duals: each output with its derivatives.
export function interpreter(sources: string[], directions = 0): Interpreter {
  const runs = (list: Run[]): Ran[] =>
    (ask({ task: 'interpret', sources, mooi, directions, runs: list }) as (Ran | { error: string })[]).map((ran) => {
      if ('error' in ran) throw new Error(ran.error);
      return ran;
    });
  const run = (process: string, params: Token, input: Token[]): Token[] => runs([{ process, params, input }])[0].output;
  return {
    kernels: (all = false) => ask({ task: 'kernels', sources, mooi, all }) as Kernel[],
    runs,
    run,
    byStreams: (process, params, input) => runs([{ process, params, input, by: 'streams' }])[0].output,
    op(process, params = []) {
      let emit = (_t: Token) => {};
      const input: Token[] = [];
      return {
        push: (t) => void input.push(t),
        end: () => run(process, params, input).forEach((t) => emit(t)),
        setEmit: (e) => void (emit = e),
      };
    },
  };
}

// A token with its derivatives, as a host makes one.
export { dualToken } from '../../runtime/cpu/runtime.js';

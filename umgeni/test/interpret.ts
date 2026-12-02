// Nile's meaning read with numbers: the interpreter (elm/src/Umgeni/Concrete.elm),
// as the tests ask it. The compiler reads the same equations with symbols,
// so a kernel run here and the same kernel compiled must agree bit for bit;
// with `directions` the numbers are duals (elm/src/Umgeni/Dual.elm) and every
// output comes with its derivatives.
//
// The interpreter is asked a library at a time: every question reads the
// Nile and the equations afresh, so `runs` takes many kernels and streams
// in one asking, and a test that has many should use it.
import { readFileSync } from 'node:fs';
import type { Op, Token } from '../src/cpu/runtime.js';
// @ts-ignore: a plain JavaScript module, with no types of its own
import { ask as askElm } from '../../elm/umgeni.mjs';

const ask = askElm as (request: object) => unknown;
const equations = (name: string) => readFileSync(new URL(`../src/semantics/${name}.mooi`, import.meta.url), 'utf8');
const mooi = Object.fromEntries(['values', 'nile', 'sugar', 'pipelines', 'streams'].map((name) => [name, equations(name)]));

// A kernel by name, with how many numbers its parameters and its tokens are.
export interface Kernel {
  name: string;
  paramWidth: number;
  inputWidth: number;
  outputWidth: number;
}

// A kernel to run: its parameters and a stream for it, as tokens hold them
// (on duals, the values and then each direction's derivatives: dualToken).
// `by: 'streams'` has streams.mooi say how the tokens follow one another,
// in place of the interpreter's own Elm.
export interface Run {
  process: string;
  params?: Token;
  input: Token[];
  by?: 'streams';
}

// What a kernel made of a stream, and the most tokens that were ever
// waiting (fed back and not yet taken) while another was being worked on.
export interface Ran {
  output: Token[];
  waiting: number;
}

export interface Interpreter {
  /** The program's kernels, in the order declared; with `all`, those with a ⇒ mid-stream and the generators too. */
  kernels(all?: boolean): Kernel[];
  /** Many runs in one asking. A run that cannot be made throws, saying why. */
  runs(list: Run[]): Ran[];
  /** The stream one kernel makes of a stream. */
  run(process: string, params: Token, input: Token[]): Token[];
  /** The same, with streams.mooi saying how the tokens follow one another. */
  byStreams(process: string, params: Token, input: Token[]): Token[];
  /** A kernel as an Op, to join with the runtime's stages: it gathers its stream, and runs when the stream ends. */
  op(process: string, params?: Token): Op;
}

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

// A token with its derivatives, as a host makes one: the values, then for
// each direction how far each value moves along it.
export const dualToken = (values: number[], n: number, moves: (direction: number) => number[]): number[] =>
  [...values, ...Array.from({ length: n }, (_, d) => moves(d)).flat()];

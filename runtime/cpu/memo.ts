import type { Emit, Op, Token } from './op.js';

export interface MemoEntry {
  P: number[];
  outputs: (Token[] | undefined)[];
}
export type Memo = WeakMap<Token[], MemoEntry>;
export const memo = (): Memo => new WeakMap();

interface Run {
  ops: Op[];
  from: number;
  input: Token[] | null;
  outputs: (Token[] | undefined)[];
}
const streamed = (): Run => ({ ops: [], from: 0, input: null, outputs: [] });

// Keeps work between runs by the input array's identity: change no array or token after a run.
export function memoPipeline(cache: Memo, P: number[], parts: (() => Op)[], barrier: boolean[], reads: number[][]): Op {
  const END = parts.length;
  let emit: Emit = () => {};
  let run: Run | null = null;

  const feedAll = (op: Op, ts: Token[]) => {
    if (op.pushAll) op.pushAll(ts);
    else for (const t of ts) op.push(t);
  };

  const wire = (start: number, r: Run): Run => {
    for (let i = start; i < END; i++) r.ops.push(parts[i]());
    r.ops.forEach((op, j) => {
      const i = start + j;
      const next = r.ops[j + 1];
      if (barrier[i] && op.setEmitAll) {
        op.setEmitAll((ts) => {
          if (r.input) {
            r.outputs[i] = ts;
            if (!next) r.outputs[END] = ts;
          }
          if (next) feedAll(next, ts);
          else for (const t of ts) emit(t);
        });
      } else if (next) op.setEmit((t) => next.push(t));
      else op.setEmit((t) => {
        if (r.input) r.outputs[END]!.push(t);
        emit(t);
      });
    });
    return r;
  };

  const reusable = (e: MemoEntry): number => {
    let best = -1;
    for (let i = 0; i < END; i++) {
      if (!reads[i].every((k) => P[k] === e.P[k])) return best;
      if (barrier[i] && e.outputs[i]) best = i;
    }
    return e.outputs[END] ? END : best;
  };

  const startRun = (ts: Token[]): Run => {
    const e = cache.get(ts);
    const c = e ? reusable(e) : -1;
    const r: Run = { ops: [], from: c + 1, input: ts, outputs: e ? e.outputs.slice(0, c + 1) : [] };
    if (c === END) {
      for (const t of e!.outputs[END]!) emit(t);
      return r;
    }
    r.outputs[END] = [];
    wire(c + 1, r);
    feedAll(r.ops[0], c >= 0 ? e!.outputs[c]! : ts);
    return r;
  };

  return {
    push(t) {
      if (END === 0) return emit(t);
      run ??= wire(0, streamed());
      run.ops[0].push(t);
    },
    pushAll(ts) {
      if (END === 0) return ts.forEach((t) => emit(t));
      if (run) {
        if (run.from > 0) throw new Error('a run from kept work takes one batch of tokens');
        run.input = null;
        return feedAll(run.ops[0], ts);
      }
      run = startRun(ts);
    },
    end() {
      run ??= wire(0, streamed());
      for (const op of run.ops) op.end();
      if (run.input) cache.set(run.input, { P: P.slice(), outputs: run.outputs });
    },
    whole: () => (run !== null && run.input !== null && run.outputs[END]) || null,
    setEmit(e) {
      emit = e;
    },
  };
}

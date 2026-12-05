// The stages the runtime supplies: the barriers that need the whole stream
// (a stable sort by keys, which GroupBy is too; Reverse), ReduceBy, and
// the two that run a pair of pipelines over one input (DupCat, DupZip).

import type { Emit, Op, Token } from './op.js';

// A stable sort by one or more keys (flattened field offsets, major first):
// by the first key, then within equal first keys by the rest, then by
// arrival. `SortBy (@x) → SortBy (@y)` fuses to keys [y, x], and GroupBy is
// the same sort by its keys.
//
// The sort itself exploits the keys rasterization produces — pixel
// coordinates, i.e. half-integers in a bounded range: tokens are bucketed by
// the integer part of the key (O(n), stable by construction), and a bucket
// only pays for a comparison sort if it actually contains distinct keys.
// For scanline data every bucket is single-keyed, so no comparisons happen
// at all; the remaining keys then sort each bucket on its own. Keys that
// don't fit (wide range, non-finite) fall back to a plain stable sort, so
// the result is always exactly a stable sort by key.
export function sortTokens(buffer: Token[], keys: number[]): Token[] {
  if (keys.length === 0) return buffer;
  const [keyIndex, ...rest] = keys;
  const n = buffer.length;
  if (n < 2) return buffer;

  let min = Infinity;
  let max = -Infinity;
  let finite = true;
  for (const t of buffer) {
    const v = t[keyIndex];
    if (!Number.isFinite(v)) {
      finite = false;
      break;
    }
    if (v < min) min = v;
    if (v > max) max = v;
  }

  // Bucket count must stay O(n) for this to be a win.
  if (!finite || max - min > 4 * n + 1024) {
    return sortTokens(buffer, rest).sort((a, b) => a[keyIndex] - b[keyIndex]); // native sort is stable
  }

  const base = Math.floor(min);
  const buckets: Token[][] = new Array(Math.floor(max) - base + 1);
  const mixed: boolean[] = new Array(buckets.length);
  for (const t of buffer) {
    const i = Math.floor(t[keyIndex]) - base;
    const b = buckets[i];
    if (b === undefined) {
      buckets[i] = [t];
    } else {
      if (t[keyIndex] !== b[0][keyIndex]) mixed[i] = true;
      b.push(t);
    }
  }
  const out: Token[] = [];
  for (let i = 0; i < buckets.length; i++) {
    let b = buckets[i];
    if (b === undefined) continue;
    b = sortTokens(b, rest);
    if (mixed[i]) b.sort((a, c) => a[keyIndex] - c[keyIndex]);
    for (const t of b) out.push(t);
  }
  return out;
}

// A barrier is a function on finite streams: buffer every token, apply f at
// end of stream, emit the result (whole, to a stage that takes batches).
// One that only reads what it is given (`reads`) takes a stream handed to
// it whole as it is, and holds no copy of it.
function barrier(f: (ts: Token[]) => Token[], reads = false): Op {
  let buffer: Token[] = [];
  let whole: Token[] | null = null; // a stream handed over whole, and nothing since
  let emit: Emit = () => {};
  let emitAll: ((ts: Token[]) => void) | null = null;
  const own = () => {
    if (whole !== null) {
      buffer = whole.slice();
      whole = null;
    }
  };
  return {
    push(t) {
      own();
      buffer.push(t);
    },
    pushAll(ts) {
      if (reads && whole === null && buffer.length === 0) {
        whole = ts;
        return;
      }
      own();
      for (const t of ts) buffer.push(t);
    },
    end() {
      const out = f(whole ?? buffer);
      buffer = [];
      whole = null;
      if (emitAll) emitAll(out);
      else for (const t of out) emit(t);
    },
    setEmit(e) {
      emit = e;
    },
    setEmitAll(e) {
      emitAll = e;
    },
  };
}

// A buffering sort stage: it stalls the streaming overlap but composes
// through the same end() propagation as any other op.
export const sortBy = (keys: number[]): Op => barrier((ts) => sortTokens(ts, keys));

// GroupBy: buffer, order by keys (major first), emit on end(). The language
// contract is key order only; a stable sort is a valid instance, so it is
// the sort.
export const groupBy = sortBy;

// ReduceBy: merge adjacent same-key runs (the upstream GroupBy guarantees
// grouping) with per-field combining functions; other fields keep the first
// token's values.
export function reduceBy(
  keyIndexes: number[],
  fields: { index: number; fn: (a: number, b: number) => number }[],
): Op {
  let cur: Token | null = null;
  let emit: Emit = () => {};
  return {
    push(t) {
      if (cur !== null && keyIndexes.every((k) => cur![k] === t[k])) {
        for (const f of fields) cur[f.index] = f.fn(cur[f.index], t[f.index]);
        return;
      }
      if (cur !== null) emit(cur);
      cur = t.slice();
    },
    end() {
      if (cur !== null) emit(cur);
      cur = null;
    },
    setEmit(e) {
      emit = e;
    },
  };
}

export const reverse = (): Op =>
  barrier((ts) => {
    const out: Token[] = new Array(ts.length);
    for (let i = 0; i < ts.length; i++) out[i] = ts[ts.length - 1 - i];
    return out;
  }, true);

// A stretch of a pipeline that works key by key, with no sort. Where a
// GroupBy is followed by kernels that keep nothing, or keep it by that key,
// and then by a ReduceBy by it, the compiler writes the three as one stage
// (Umgeni.ByKey says when, Umgeni.Js how). Every key is given a cell; what
// the kernels keep and what the reduction has so far are tables with a row
// for each cell; and each token is taken in the order it came, with its
// cell. The groups are then given in the order of their keys. Every number
// is what the sort and the stages after it would have made: the tokens of
// one key still meet in the order they arrived.
export interface Keyed {
  take(t: Token, cell: number): void;
  give(cell: number, emit: Emit): void;
}

export const byKey = (keyIndexes: number[], make: (cells: number) => Keyed): Op =>
  barrier((ts) => {
    const out: Token[] = [];
    if (ts.length === 0) return out;
    const emit = (t: Token) => {
      out.push(t);
    };
    const grid = gridOf(ts, keyIndexes);
    if (grid !== null) {
      // Cells in rows: a cell's number is its keys' whole parts, major
      // first, so the cells in order are the keys in order.
      const { base, size, count } = grid;
      const keyed = make(count);
      for (const t of ts) {
        let cell = 0;
        for (let j = 0; j < keyIndexes.length; j++) cell = cell * size[j] + Math.floor(t[keyIndexes[j]]) - base[j];
        keyed.take(t, cell);
      }
      for (let cell = 0; cell < count; cell++) keyed.give(cell, emit);
      return out;
    }
    // Keys that make no grid: a cell for each as it is first met, and the
    // cells put in the order of their keys afterwards.
    const cells = new Int32Array(ts.length);
    const first: Token[] = [];
    const met = new Map<number, unknown>();
    const last = keyIndexes.length - 1;
    ts.forEach((t, i) => {
      let under = met;
      for (let j = 0; j < last; j++) {
        let next = under.get(t[keyIndexes[j]]) as Map<number, unknown> | undefined;
        if (next === undefined) under.set(t[keyIndexes[j]], (next = new Map()));
        under = next;
      }
      let cell = under.get(t[keyIndexes[last]]) as number | undefined;
      if (cell === undefined) {
        cell = first.length;
        under.set(t[keyIndexes[last]], cell);
        first.push(t);
      }
      cells[i] = cell;
    });
    const keyed = make(first.length);
    ts.forEach((t, i) => keyed.take(t, cells[i]));
    const inOrder = first.map((_, cell) => cell).sort((a, b) => {
      for (const k of keyIndexes) if (first[a][k] !== first[b][k]) return first[a][k] - first[b][k];
      return 0;
    });
    for (const cell of inOrder) keyed.give(cell, emit);
    return out;
  }, true);

// The keys as a grid, if they make one: every key a whole number plus the
// same part of one (a pixel's middle is its number and a half), and not so
// spread out that most of the grid would be empty. Then a key's place is
// its whole part less the least there is.
function gridOf(ts: Token[], keyIndexes: number[]): { base: number[]; size: number[]; count: number } | null {
  const base: number[] = [];
  const size: number[] = [];
  let count = 1;
  for (const k of keyIndexes) {
    const part = ts[0][k] - Math.floor(ts[0][k]);
    let min = Infinity;
    let max = -Infinity;
    for (const t of ts) {
      const v = t[k];
      if (v - Math.floor(v) !== part) return null; // and so for a key that is not a number
      if (v < min) min = v;
      if (v > max) max = v;
    }
    base.push(Math.floor(min));
    size.push(Math.floor(max) - Math.floor(min) + 1);
    count *= size[size.length - 1];
  }
  return count <= 4 * ts.length + 1024 ? { base, size, count } : null;
}

// DupCat: the first branch streams; the second replays the buffered input
// once the first has finished.
export function dupCat(a: Op, b: Op): Op {
  const buffer: Token[] = [];
  return {
    push(t) {
      buffer.push(t);
      a.push(t);
    },
    end() {
      a.end();
      for (const t of buffer) b.push(t);
      b.end();
    },
    setEmit(e) {
      a.setEmit(e);
      b.setEmit(e);
    },
  };
}

// DupZip: both branches stream; each output of the first pairs with the
// matching output of the second, emitted as soon as both exist.
export function dupZip(a: Op, b: Op): Op {
  const qa: Token[] = [];
  const qb: Token[] = [];
  let emit: Emit = () => {};
  a.setEmit((t) => void qa.push(t));
  b.setEmit((t) => void qb.push(t));
  const pair = () => {
    const n = Math.min(qa.length, qb.length);
    for (let i = 0; i < n; i++) emit([...qa[i], ...qb[i]]);
    qa.splice(0, n);
    qb.splice(0, n);
  };
  return {
    push(t) {
      a.push(t);
      b.push(t);
      pair();
    },
    end() {
      a.end();
      b.end();
      pair();
    },
    setEmit(e) {
      emit = e;
    },
  };
}


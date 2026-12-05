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
// for each cell; and each token is taken as it comes, with its cell, and
// then let go. So the stage holds a row for each key and never the stream.
// At the end the groups are given in the order of their keys. Every number
// is what the sort and the stages after it would have made: the tokens of
// one key still meet in the order they arrived.
export interface Keyed {
  /** Room in the tables for so many cells: what is in them stays. */
  grow(cells: number): void;
  take(t: Token, cell: number): void;
  give(cell: number, emit: Emit): void;
}

export function byKey(keyIndexes: number[], make: () => Keyed): Op {
  let keyed: Keyed | null = null;
  let cells: Cells | null = null;
  let room = 0;
  let emit: Emit = () => {};
  let emitAll: ((ts: Token[]) => void) | null = null;
  const take = (t: Token) => {
    cells ??= onAGrid(keyIndexes, t) ?? asMet(keyIndexes, []);
    let cell = cells.of(t);
    if (cell < 0) {
      cells = asMet(keyIndexes, cells.keys());
      cell = cells.of(t);
    }
    if (cells.count > room) {
      room = Math.max(1024, Math.ceil(room * 1.5), cells.count);
      keyed!.grow(room);
    }
    keyed!.take(t, cell);
  };
  return {
    push(t) {
      keyed ??= make();
      take(t);
    },
    pushAll(ts) {
      keyed ??= make();
      for (let i = 0; i < ts.length; i++) take(ts[i]);
    },
    end() {
      const out: Token[] = [];
      const given = keyed;
      if (cells !== null && given !== null) cells.inOrder((cell) => given.give(cell, (t) => void out.push(t)));
      keyed = null;
      cells = null;
      room = 0;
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

// A table with room for so many cells, each `width` numbers, holding what
// the table before it held; the new cells start as `fill`.
export function grown<Table extends Float64Array | Uint8Array>(table: Table, cells: number, width: number, fill: number): Table {
  const next = new (table.constructor as new (length: number) => Table)(cells * width);
  if (fill !== 0) next.fill(fill, table.length);
  next.set(table);
  return next;
}

// The keys met so far, each with a cell: a number from 0, in the order the
// keys were first met, so a cell's number never changes.
interface Cells {
  count: number;
  /** The cell of a token's key, a new one if the key is new; or -1 if the
   *  key cannot be given one this way. */
  of(t: Token): number;
  /** Every cell, in the order of the keys. */
  inOrder(each: (cell: number) => void): void;
  /** Every cell's key, cell by cell, one number after another. */
  keys(): number[];
}

// Keys on a grid: every key a whole number plus the same part of one (a
// pixel's middle is its number and a half). Then a cell is found by its
// keys' whole parts, one after another, each a place in a list that starts
// at the least met so far. A list grows at either end as keys arrive, twice
// as long each time, so that a row of pixels met one by one is not a list
// made again for each.
type Listed<Item> = { base: number; items: Item[] | Int32Array };
const FARTHEST = 1 << 22; // a list longer than this is no grid worth having

function onAGrid(keyIndexes: number[], first: Token): Cells | null {
  const parts = keyIndexes.map((k) => first[k] - Math.floor(first[k]));
  if (!parts.every(Number.isFinite)) return null;
  const last = keyIndexes.length - 1;
  const lastKey = keyIndexes[last];
  const lastPart = parts[last];
  const leaf = (at: number): Listed<number> => ({ base: at, items: new Int32Array(16).fill(-1) });
  const branch = (at: number): Listed<unknown> => ({ base: at, items: new Array(16) });
  const root: Listed<unknown> = last === 0 ? leaf(Math.floor(first[lastKey])) : branch(Math.floor(first[keyIndexes[0]]));
  let off = false;

  // The place of a whole number in a list, the list made longer if it must be.
  const place = (list: Listed<unknown>, whole: number): number => {
    const length = list.items.length;
    let at = whole - list.base;
    if (at >= 0 && at < length) return at;
    const least = Math.min(whole, at < 0 ? list.base - length : list.base);
    const most = Math.max(whole, at < 0 ? list.base + length - 1 : list.base + 2 * length - 1);
    if (most - least >= FARTHEST) {
      off = true;
      return -1;
    }
    const longer = list.items instanceof Int32Array ? new Int32Array(most - least + 1).fill(-1) : new Array(most - least + 1);
    if (longer instanceof Int32Array) longer.set(list.items as Int32Array, list.base - least);
    else for (let i = 0; i < length; i++) longer[list.base - least + i] = (list.items as unknown[])[i];
    list.items = longer;
    list.base = least;
    return whole - least;
  };

  const cells: Cells = {
    count: 0,
    of(t) {
      let list = root;
      for (let j = 0; j < last; j++) {
        const value = t[keyIndexes[j]];
        const whole = Math.floor(value);
        if (value - whole !== parts[j]) return -1; // and so for a key that is not a number
        const at = place(list, whole);
        if (off) return -1;
        const lists = list.items as (Listed<unknown> | undefined)[];
        list = lists[at] ??= j + 1 === last ? leaf(Math.floor(t[lastKey])) : branch(Math.floor(t[keyIndexes[j + 1]]));
      }
      const value = t[lastKey];
      const whole = Math.floor(value);
      if (value - whole !== lastPart) return -1;
      const at = place(list, whole);
      if (off) return -1;
      const ids = list.items as Int32Array;
      if (ids[at] < 0) ids[at] = cells.count++;
      return ids[at];
    },
    inOrder(each) {
      const through = (list: Listed<unknown>, depth: number) => {
        if (depth === last) {
          for (const id of list.items as Int32Array) if (id >= 0) each(id);
        } else {
          for (const under of list.items as (Listed<unknown> | undefined)[]) if (under !== undefined) through(under, depth + 1);
        }
      };
      through(root, 0);
    },
    keys() {
      const keys: number[] = new Array(cells.count * keyIndexes.length);
      const met: number[] = [];
      const through = (list: Listed<unknown>, depth: number) => {
        for (let i = 0; i < list.items.length; i++) {
          const under = list.items[i];
          if (under === undefined || (depth === last && (under as number) < 0)) continue;
          met[depth] = list.base + i + parts[depth];
          if (depth === last) for (let j = 0; j <= last; j++) keys[(under as number) * (last + 1) + j] = met[j];
          else through(under as Listed<unknown>, depth + 1);
        }
      };
      through(root, 0);
      return keys;
    },
  };
  return cells;
}

// Keys on no grid: each looked up as it is, and the cells put in the order
// of their keys at the end. `keys` are those of the cells there are already.
function asMet(keyIndexes: number[], keys: number[]): Cells {
  const wide = keyIndexes.length;
  const last = wide - 1;
  const root = new Map<number, unknown>();
  const under = (key: (j: number) => number): Map<number, unknown> => {
    let map = root;
    for (let j = 0; j < last; j++) {
      let next = map.get(key(j)) as Map<number, unknown> | undefined;
      if (next === undefined) map.set(key(j), (next = new Map()));
      map = next;
    }
    return map;
  };
  const cells: Cells = {
    count: keys.length / wide,
    of(t) {
      const map = under((j) => t[keyIndexes[j]]);
      let cell = map.get(t[keyIndexes[last]]) as number | undefined;
      if (cell === undefined) {
        cell = cells.count++;
        map.set(t[keyIndexes[last]], cell);
        for (const k of keyIndexes) keys.push(t[k]);
      }
      return cell;
    },
    inOrder(each) {
      const order = Array.from({ length: cells.count }, (_, cell) => cell).sort((a, b) => {
        for (let j = 0; j < wide; j++) if (keys[a * wide + j] !== keys[b * wide + j]) return keys[a * wide + j] - keys[b * wide + j];
        return 0;
      });
      for (const cell of order) each(cell);
    },
    keys: () => keys,
  };
  for (let cell = 0; cell < cells.count; cell++) under((j) => keys[cell * wide + j]).set(keys[cell * wide + last], cell);
  return cells;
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


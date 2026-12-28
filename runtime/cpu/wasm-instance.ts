import type { Emit, Op } from './op.js';

export const wasmModule = (bytes: number[]): WebAssembly.Module => new WebAssembly.Module(Uint8Array.from(bytes));

// Where a wasm pipeline's output and batch-input buffers sit in its memory, and their token widths.
export interface WasmLayout {
  outBase: number;
  outWidth: number;
  inBase: number;
  inWidth: number;
  inTokens: number;
}

interface WasmExports {
  memory: WebAssembly.Memory;
  push: (...t: number[]) => number;
  pushAll: (n: number) => number;
  init: () => void;
  end: () => number;
  out: WebAssembly.Global;
}
interface Pooled {
  x: WasmExports;
  drain: () => void;
}
const pools = new WeakMap<WebAssembly.Module, Pooled[]>();

type Reader = (mem: Float64Array, p: number) => number[];
const readers = new Map<number, Reader>();
function tokenReader(width: number): Reader {
  let r = readers.get(width);
  if (!r) {
    // eslint-disable-next-line @typescript-eslint/no-implied-eval
    r = new Function('mem', 'p', `return [${Array.from({ length: width }, (_, i) => `mem[p + ${i}]`).join(', ')}];`) as unknown as Reader;
    readers.set(width, r);
  }
  return r;
}

// An Op on an instance of the module, borrowed from a pool and returned at end().
export function wasmPipeline(module: WebAssembly.Module, layout: WasmLayout, params: number[]): Op {
  const { outBase, outWidth, inBase, inWidth, inTokens } = layout;
  let emit: Emit = () => {};
  const pool = pools.get(module) ?? [];
  pools.set(module, pool);
  let inst = pool.pop();
  if (!inst) {
    const holder: Pooled = { x: null as unknown as WasmExports, drain: () => {} };
    holder.x = new WebAssembly.Instance(module, { env: { drain: () => holder.drain() } }).exports as unknown as WasmExports;
    inst = holder;
  }
  const x = inst.x;
  let mem = new Float64Array(x.memory.buffer);
  const base = outBase / 8;
  const token = tokenReader(outWidth);
  const drain = (stop: number = x.out.value as number) => {
    if (mem.buffer !== x.memory.buffer) mem = new Float64Array(x.memory.buffer);
    for (let p = base; p < stop / 8; p += outWidth) emit(token(mem, p));
    x.out.value = outBase;
  };
  inst.drain = () => drain();
  mem.set(params, 0);
  x.init();
  const call: (...t: number[]) => number = x.push;
  const done = (stop: number) => {
    if (stop !== outBase) drain(stop);
  };
  return {
    push: (t) => done(call(...t)),
    pushAll(ts) {
      for (let k = 0; k < ts.length; k += inTokens) {
        const m = Math.min(inTokens, ts.length - k);
        if (mem.buffer !== x.memory.buffer) mem = new Float64Array(x.memory.buffer);
        let o = inBase / 8;
        for (let j = 0; j < m; j++) {
          const t = ts[k + j];
          for (let i = 0; i < inWidth; i++) mem[o++] = t[i];
        }
        done(x.pushAll(m));
      }
    },
    end() {
      done(x.end());
      inst!.drain = () => {};
      pool.push(inst!);
    },
    setEmit(e) {
      emit = e;
    },
  };
}


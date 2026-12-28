import type { ParamSig, TokenLayout } from '../ir.js';
import { run, type Op, type Token } from './op.js';

// A process's parameters: flat in declaration order, or by name (a record is its fields as an array).
export type Params = number[] | { [name: string]: number | readonly NestedNumbers[] };
type NestedNumbers = number | readonly NestedNumbers[];

// What generated code registers under a process's name: its Op, over its parameters.
export type Factory = (P?: Params) => Op;

// Lets each factory in R take its parameters by name too, checked against the process's signature.
export function nameParams(R: Record<string, Factory>, signatures: Record<string, ParamSig[]>): void {
  for (const [process, sig] of Object.entries(signatures)) {
    const factory = R[process];
    if (!factory) continue;
    R[process] = (P?: Params) =>
      factory(P === undefined || Array.isArray(P) ? (P as number[] | undefined) : flattenNamed(`${process} takes`, sig, P));
  }
}

function flattenNamed(what: string, fields: ParamSig[], named: Exclude<Params, number[]>): number[] {
  const expected = () => `${what} ${fields.map((p) => `${p.name} (${p.width})`).join(', ')}`;
  const out: number[] = [];
  for (const p of fields) {
    const v = named[p.name];
    if (v === undefined) throw new Error(`missing '${p.name}': ${expected()}`);
    const start = out.length;
    if (typeof v === 'number') out.push(v);
    else if (v.some(Array.isArray)) out.push(...((v as unknown[]).flat(Infinity as 1) as number[]));
    else for (let i = 0; i < v.length; i++) out.push(v[i] as number);
    if (out.length - start !== p.width) throw new Error(`'${p.name}' needs ${p.width} number(s), got ${out.length - start}: ${expected()}`);
  }
  for (const k in named) {
    if (!fields.some((p) => p.name === k)) throw new Error(`unknown '${k}': ${expected()}`);
  }
  return out;
}

const meta = <T,>(R: object, sym: symbol): T | undefined => (R as Record<symbol, T | undefined>)[sym];
function describe<T>(R: object, sym: symbol, value: T): T {
  Object.defineProperty(R, sym, { value });
  return value;
}

const HOSTS = Symbol.for('midlands.nile.hosts');
type Slot = { factory: ((P: number[]) => Op) | null };

// The place generated code holds for a process declared by signature alone, for the host to provide.
export function hostProcess(R: object, name: string): Factory {
  const hosts = meta<Map<string, Slot>>(R, HOSTS) ?? describe(R, HOSTS, new Map<string, Slot>());
  const slot: Slot = { factory: null };
  hosts.set(name, slot);
  return (P) => {
    if (!slot.factory) throw new Error(`'${name}' is a process the host supplies, and this host has not provided it (nile.provide)`);
    return slot.factory(Array.isArray(P) ? P : []);
  };
}

function provide(R: object, name: string, factory: (P: number[]) => Op): void {
  const slot = meta<Map<string, Slot>>(R, HOSTS)?.get(name);
  if (!slot) throw new Error(`'${name}' is not a process the host supplies (declared as 'Name :: (params) : In >> Out')`);
  slot.factory = factory;
}

const TYPES = Symbol.for('midlands.nile.types');
export const describeTypes = (R: object, types: Record<string, TokenLayout>): void => void describe(R, TYPES, types);

const OPS = Symbol.for('midlands.nile.ops');
export const describeOps = (R: object, count: () => number): void => void describe(R, OPS, count);
export const opsCounter = (R: object): (() => number) | undefined => meta(R, OPS);

// A named record type, for reading and building its tokens by field name ('n', or dotted: 'C.r').
export interface TokenType {
  name: string;
  width: number;
  at(path: string): number;
  get(t: Token, path: string): number | number[];
  make(fields: Exclude<Params, number[]>): Token;
}

function tokenType(name: string, layout: TokenLayout): TokenType {
  const field = (path: string) => {
    const f = layout.fields[path];
    if (!f) throw new Error(`'${path}' is not a field of ${name}: ${Object.keys(layout.fields).join(', ')}`);
    return f;
  };
  const top = Object.entries(layout.fields)
    .filter(([path]) => !path.includes('.'))
    .sort((a, b) => a[1].at - b[1].at)
    .map(([path, f]) => ({ name: path, width: f.width }));
  return {
    name,
    width: layout.width,
    at: (path) => field(path).at,
    get: (t, path) => {
      const f = field(path);
      return f.width === 1 ? t[f.at] : t.slice(f.at, f.at + f.width);
    },
    make: (fields) => flattenNamed(`${name} has`, top, fields),
  };
}

export interface RunnableOp extends Op {
  run(tokens: Token[]): Token[];
}
export type ProcessFn = (params?: Params) => RunnableOp;

// A library for its host: each process by name, its record types, and provide for a host process.
export type Api = { readonly [process: string]: ProcessFn } & {
  readonly types: { readonly [name: string]: TokenType };
  readonly provide: (name: string, factory: (P: number[]) => Op) => void;
};

export function api(registry: Record<string, Factory>): Api {
  const out: Record<string, unknown> = {};
  for (const [name, factory] of Object.entries(registry)) {
    out[name] = (P?: Params) => {
      const op = factory(P) as RunnableOp;
      op.run = (tokens) => run(op, tokens);
      return op;
    };
  }
  const layouts = meta<Record<string, TokenLayout>>(registry, TYPES) ?? {};
  out.types = Object.fromEntries(Object.entries(layouts).map(([name, layout]) => [name, tokenType(name, layout)]));
  out.provide = (name: string, factory: (P: number[]) => Op) => provide(registry, name, factory);
  return out as Api;
}

// A token for a library compiled with n directions: its values, then each direction's moves of them.
export const dualToken = (values: number[], n: number, moves: (direction: number) => number[]): number[] =>
  [...values, ...Array.from({ length: n }, (_, d) => moves(d)).flat()];

import { describe, expect, it } from 'vitest';
import { compileLibrary, makeStreamer } from '../../runtime/compile.js';

const t = (b: boolean) => (b ? 1 : 0);
const BIN: Record<string, { nile: string; f: (a: number, b: number) => number }> = {
  add: { nile: '+', f: (a, b) => a + b },
  sub: { nile: '-', f: (a, b) => a - b },
  mul: { nile: '×', f: (a, b) => a * b },
  div: { nile: '/', f: (a, b) => a / b },
  lt: { nile: '<', f: (a, b) => t(a < b) },
  le: { nile: '≤', f: (a, b) => t(a <= b) },
  gt: { nile: '>', f: (a, b) => t(a > b) },
  ge: { nile: '≥', f: (a, b) => t(a >= b) },
  eq: { nile: '=', f: (a, b) => t(a === b) },
  ne: { nile: '≠', f: (a, b) => t(a !== b) },
  and: { nile: '∧', f: (a, b) => t(a !== 0 && b !== 0) },
  or: { nile: '∨', f: (a, b) => t(a !== 0 || b !== 0) },
};
const UN: Record<string, { nile: string; f: (a: number) => number }> = {
  neg: { nile: '-_', f: (a) => -a },
  not: { nile: '¬_', f: (a) => t(a === 0) },
  sqrt: { nile: '√_', f: Math.sqrt },
  floor: { nile: '⌊_⌋', f: Math.floor },
  ceil: { nile: '⌈_⌉', f: Math.ceil },
};

const VALUES = [0, -0, 1, -1, 0.5, -2.5, 3, Infinity, -Infinity, NaN, 1e-300, 7.75];
// Nile spelling of an application: infix, prefix ('-_'), or outfix ('⌊_⌋').
const apply = (glyph: string, a: string, b?: string) =>
  b !== undefined ? `${a} ${glyph} ${b}` : glyph.replace('_', ` ${a} `);

describe('scalar operators: every backend agrees with the table', () => {
  const kernels = [
    ...Object.entries(BIN).map(([n, op]) => `B${n} : (Real, Real) >> Real\n    ∀ (a, b)\n        >> ${apply(op.nile, 'a', 'b')}\n`),
    ...Object.entries(UN).map(([n, op]) => `U${n} : Real >> Real\n    ∀ a\n        >> ${apply(op.nile, 'a')}\n`),
  ];
  const pipes = [...Object.keys(BIN).map((n) => `B${n}`), ...Object.keys(UN).map((n) => `U${n}`)]
    .map((k) => `P${k} : ${k.startsWith('B') ? '(Real, Real)' : 'Real'} >> Real\n    ⇒ ${k} → (→)\n`);
  const libraries = [{}, { target: 'wasm' as const }, { boolCond: false, cse: false }]
    .map((o) => compileLibrary([...kernels, ...pipes], o));
  it('exercises the wasm backend', () => expect(libraries[1].source).toContain('rt.wasmPipeline('));

  for (const [name, op] of Object.entries(BIN)) {
    it(`${op.nile} (${name})`, () => {
      for (const p of libraries) {
        expect(p.unsupported).toEqual([]);
        const s = makeStreamer(p, `PB${name}`);
        for (const a of VALUES) for (const b of VALUES) expect(Object.is(s.push([a, b])[0][0], op.f(a, b))).toBe(true);
      }
    });
  }
  for (const [name, op] of Object.entries(UN)) {
    it(`${op.nile} (${name})`, () => {
      for (const p of libraries) {
        const s = makeStreamer(p, `PU${name}`);
        for (const a of VALUES) expect(Object.is(s.push([a])[0][0], op.f(a))).toBe(true);
      }
    });
  }
});

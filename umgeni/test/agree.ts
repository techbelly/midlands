import { expect, it } from 'vitest';
import { compileLibrary } from '../../runtime/compile.js';
import { run } from '../../runtime/cpu/runtime.js';
import { interpreter, type Ran, type Run } from './interpret.js';

let seed = 1;
const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
const value = () => [0, 1, -1, 0.5, 2, 3.25, -2.75][Math.floor(rnd() * 7)] + (rnd() < 0.5 ? 0 : Math.round(rnd() * 160) / 16);

// Tests that interpreter and compiler agree bit for bit on every plain kernel; call in a describe().
export function agree(sources: string[]) {
  const compiled = compileLibrary(sources);
  const interpreted = interpreter(sources);
  const kernels = interpreted.kernels().filter((k) => k.name in compiled.api);
  const trials: Run[] = kernels.flatMap((k) =>
    Array.from({ length: 12 }, (_, trial) => ({
      process: k.name,
      params: Array.from({ length: k.paramWidth }, value),
      input: Array.from({ length: 1 + (trial % 6) }, () => Array.from({ length: k.inputWidth }, value)),
    })));
  let answers: Ran[] | null = null;
  const answer = (at: number): number[][] => (answers ??= interpreted.runs(trials))[at].output;

  it('covers the kernels', () => expect(interpreted.kernels().length).toBeGreaterThan(3));
  kernels.forEach(({ name }, k) => {
    it(name, () => {
      for (let trial = 0; trial < 12; trial++) {
        const { params, input } = trials[12 * k + trial];
        const want = run(compiled.api[name](params), input.map((t) => [...t]));
        const got = answer(12 * k + trial);
        expect(got.length, `${name} #outputs`).toBe(want.length);
        got.forEach((t, i) => t.forEach((x, j) => expect(Object.is(x, want[i][j]), `${name} out ${i}.${j}: ${x} vs ${want[i][j]}`).toBe(true)));
      }
    });
  });
}

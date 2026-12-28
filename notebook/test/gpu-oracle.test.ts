import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { ORACLE_FILE, scenarios, unpack, type Oracle } from '../tools/gpu-scenarios.js';

const oracle = JSON.parse(readFileSync(ORACLE_FILE, 'utf8')) as Oracle;
const recordable = scenarios.filter((s) => s.cpu);

describe(`the CPU against the GPU's recorded answers (${ORACLE_FILE})`, () => {
  it('records every scenario that has a CPU side, and nothing else', () => {
    expect(Object.keys(oracle.results).sort()).toEqual(recordable.map((s) => s.what).sort());
  });

  for (const s of recordable) {
    it(s.what, () => {
      const recorded = oracle.results[s.what];
      expect(recorded, `${s.what}: not recorded; run npm run record:gpu on a machine with a GPU`).toBeDefined();
      expect(s.compare(s.what, s.cpu!(), unpack(recorded))).toMatch(/: ok, /);
    });
  }
});

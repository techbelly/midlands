// The candidate notation for Nile's equations (umgeni/meaning/notation/):
// the same meaning written with the Nile on the page. Read in place of
// the originals they must compile every library to exactly what is recorded.
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { geziraWhole, libraries, library, mooi, read } from './sources.mjs';

const recorded = JSON.parse(readFileSync(new URL('../../tools/corpus.json', import.meta.url), 'utf8'));
const hashOf = (source) => createHash('sha256').update(source).digest('hex').slice(0, 16);
const candidate = { ...mooi, ...Object.fromEntries(['nile', 'sugar', 'pipelines'].map((name) => [name, read(`umgeni/meaning/notation/${name}.mooi`)])) };

describe.skipIf(!hasElm)("Nile's equations with the Nile on the page", () => {
  for (const name of libraries) {
    it(`compile ${name} to what is recorded`, () => {
      expect(hashOf(ask({ task: 'compile', sources: library(name), mooi: candidate }).source)).toBe(recorded[name]);
    });
  }
  it('compile gezira whole to what is recorded', () => {
    expect(hashOf(ask({ task: 'compile', sources: geziraWhole(), mooi: candidate }).source)).toBe(recorded.gezira);
  });
});

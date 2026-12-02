// The Elm compiler's generated code, held to the hashes recorded in
// tools/corpus.json: every demo library as JavaScript and as JavaScript
// with WebAssembly inside (a module's bytes are written out in the source),
// and gezira whole as JavaScript. The TypeScript compiler is held to the
// same recording (tools/corpus.test.ts), so the two write the same text.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { librarySourceTexts, read } from '../../demos/src/sources.ts';
import { ask, hasElm } from '../umgeni.mjs';

const recorded = JSON.parse(readFileSync(new URL('../../tools/corpus.json', import.meta.url), 'utf8'));
const hashOf = (source) => createHash('sha256').update(source).digest('hex').slice(0, 16);
export const mooi = Object.fromEntries(['values', 'nile', 'sugar', 'pipelines'].map((name) => [name, read(`umgeni/src/semantics/${name}.mooi`)]));

const libraries = readdirSync(new URL('../../demos/nl/', import.meta.url)).filter((f) => f.endsWith('.nl-lib'));
// types.nl defines the operators the other files use, so it comes first.
const gezira = ['types.nl', ...readdirSync(new URL('../../gezira/', import.meta.url)).filter((f) => f.endsWith('.nl') && f !== 'types.nl').sort()];

describe.skipIf(!hasElm)('the code the Elm compiler generates', () => {
  for (const lib of libraries) {
    it(`for ${lib}, as JavaScript, is what is recorded`, () => {
      const compiled = ask({ task: 'compile', sources: librarySourceTexts(`demos/nl/${lib}`), mooi });
      expect(hashOf(compiled.source)).toBe(recorded[lib]);
    });

    it(`for ${lib}, with WebAssembly inside, is what is recorded`, () => {
      const compiled = ask({ task: 'compile', sources: librarySourceTexts(`demos/nl/${lib}`), mooi, options: { target: 'wasm' } });
      expect(hashOf(compiled.source)).toBe(recorded[`${lib} (wasm)`]);
    });
  }

  it('for gezira whole, as JavaScript, is what is recorded', () => {
    const compiled = ask({ task: 'compile', sources: gezira.map((f) => read(`gezira/${f}`)), mooi });
    expect(hashOf(compiled.source)).toBe(recorded.gezira);
  });
});

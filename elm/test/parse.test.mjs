// The Nile parser in Elm against the one in TypeScript: every library the
// demos compile, and every source file of gezira and roda in one program,
// gives the same syntax tree.
import { readdirSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { librarySourceTexts, read } from '../../demos/src/sources.ts';
import { parseProgram } from '../../umgeni/src/parser.ts';
import { ask, hasElm } from '../umgeni.mjs';

const libraries = readdirSync(new URL('../../demos/nl/', import.meta.url)).filter((f) => f.endsWith('.nl-lib'));

describe.skipIf(!hasElm)('the Nile parser in Elm', () => {
  for (const lib of libraries) {
    it(`reads ${lib} as the TypeScript parser does`, async () => {
      const sources = librarySourceTexts(`demos/nl/${lib}`);
      const elm = await ask({ task: 'parse', sources });
      const ts = JSON.parse(JSON.stringify(parseProgram(sources).modules));
      expect(elm.length).toBe(ts.length);
      ts.forEach((module, m) => module.decls.forEach((decl, d) => expect(elm[m].decls[d], `${lib}, file ${m}, ${decl.name ?? decl.op}`).toEqual(decl)));
      expect(elm).toEqual(ts);
    });
  }

  it('says where a program is not Nile', async () => {
    await expect(ask({ task: 'parse', sources: ['Point <: (x, y : Real)\n\nBroken : Point >> Point\n    ∀ (x, y)\n        >> (x, , y)\n'] })).rejects.toThrow(/Broken/);
    await expect(ask({ task: 'parse', sources: ['A : Real >> Real\n    ∀ x\n        >> (x\n'] })).rejects.toThrow(/unclosed bracket/);
  });
});

// Elaboration in Elm against elaboration in TypeScript: every library the
// demos compile gives the same IR, the same list of what is unsupported (and
// why), and the same templates. The equations (umgeni/src/semantics/*.mooi)
// are the same text for both.
import { readdirSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { librarySourceTexts, read } from '../../demos/src/sources.ts';
import { elaborateProgram } from '../../umgeni/src/elaborate.ts';
import { parseProgram } from '../../umgeni/src/parser.ts';
import { ask, hasElm } from '../umgeni.mjs';

const libraries = readdirSync(new URL('../../demos/nl/', import.meta.url)).filter((f) => f.endsWith('.nl-lib'));
export const mooi = Object.fromEntries(['values', 'nile', 'sugar', 'pipelines'].map((name) => [name, read(`umgeni/src/semantics/${name}.mooi`)]));

describe.skipIf(!hasElm)('elaboration in Elm', () => {
  for (const lib of libraries) {
    it(`gives ${lib} the IR the TypeScript elaboration does`, async () => {
      const sources = librarySourceTexts(`demos/nl/${lib}`);
      const elm = await ask({ task: 'elaborate', sources, mooi });
      const ts = JSON.parse(JSON.stringify(elaborateProgram(parseProgram(sources).modules)));
      expect(elm.templates).toEqual(ts.templates);
      expect(elm.unsupported).toEqual(ts.unsupported);
      expect(elm.ir.processes.map((p) => p.name)).toEqual(ts.ir.processes.map((p) => p.name));
      ts.ir.processes.forEach((p, i) => expect(elm.ir.processes[i], `${lib}: ${p.name}`).toEqual(p));
      expect(elm.ir).toEqual(ts.ir);
    });
  }

  // What is beyond the compiler, or wrong, is refused process by process,
  // with the same reason, and the rest compiles.
  it('refuses what the TypeScript elaboration refuses, for the same reasons', async () => {
    const sources = [`Point <: (x, y : Real)

UnknownOperator : Point >> Point
    ∀ (x, y)
        >> (x ⊛ y, y)

UnknownStage : Point >> Point
    ⇒ Nowhere → Swap

Misfit : Point >> Real
    ∀ p
        >> p

NoSuchState : Point >> Point
    ∀ (x, y)
        z' = x
        >> (x, y)

NoSuchField : Point >> Point
    ∀ p
        >> (p.z, p.x)

SortsByNothing : Point >> Point
    ⇒ SortBy (@z)

AfterForward : Point >> Point
    ∀ (x, y)
        ⇒ Swap
        >> (x, y)

UsesBroken : Point >> Point
    ⇒ Swap → UnknownOperator

UsesThat : Point >> Point
    ⇒ UsesBroken → Swap

Swap : Point >> Point
    ∀ (x, y)
        >> (y, x)

Twice : Point >> Point
    ⇒ Swap → Swap
`];
    const elm = await ask({ task: 'elaborate', sources, mooi });
    const ts = JSON.parse(JSON.stringify(elaborateProgram(parseProgram(sources).modules)));
    expect(ts.unsupported.length).toBeGreaterThanOrEqual(8);
    expect(elm.unsupported).toEqual(ts.unsupported);
    expect(elm.ir).toEqual(ts.ir);
    expect(elm.ir.processes.map((p) => p.name)).toEqual(['Swap', 'Twice']);
  });

  it('says so when a program names a type nobody declared', async () => {
    const sources = ['Odd <: (a : Missing)\n'];
    expect(() => elaborateProgram(parseProgram(sources).modules)).toThrow(/unknown type 'Missing'/);
    await expect(ask({ task: 'elaborate', sources, mooi })).rejects.toThrow(/unknown type 'Missing'/);
  });
});

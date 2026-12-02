// A library compiled as its own derivative, in Elm (Umgeni.Pass.Derivative)
// against the TypeScript (umgeni/src/passes/derivative.ts): the same
// JavaScript, text for text, which is also held to hashes recorded here, so
// that this file still says something when the TypeScript is gone. And what
// has no derivative is refused by name, for the same reasons.
import { createHash } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { librarySourceTexts, read } from '../../demos/src/sources.ts';
import { compileLibrary } from '../../umgeni/src/compile.ts';
import { ask, hasElm } from '../umgeni.mjs';

const mooi = Object.fromEntries(['values', 'nile', 'sugar', 'pipelines'].map((name) => [name, read(`umgeni/src/semantics/${name}.mooi`)]));
const hashOf = (source) => createHash('sha256').update(source).digest('hex').slice(0, 16);

// The two libraries the demos compile as derivatives, each in a few
// directions and in many, and one with processes that have none: the
// generated JavaScript's hash.
const RECORDED = [
  ['derivative.nl-lib', 2, '361a131fa15d3c18'],
  ['derivative.nl-lib', 8, '3138f90ec48cb653'],
  ['derivative.nl-lib', 64, '309c9ea7c654ef05'],
  ['hinting.nl-lib', 2, '9b70d11f674decec'],
  ['hinting.nl-lib', 8, 'dbb76377f34eb6cb'],
  ['samples.nl-lib', 2, '07dbe27672880a03'],
];

describe.skipIf(!hasElm)('a library as its own derivative, compiled by Elm', () => {
  for (const [lib, directions, hash] of RECORDED) {
    it(`${lib} in ${directions} directions is the JavaScript the TypeScript writes, and what is recorded`, () => {
      const sources = librarySourceTexts(`demos/nl/${lib}`);
      const elm = ask({ task: 'compile', sources, mooi, options: { directions } });
      const ts = compileLibrary(sources, { directions });
      expect(elm.source === ts.source, 'the same text').toBe(true);
      expect(elm.unsupported).toEqual(ts.unsupported);
      expect(hashOf(elm.source)).toBe(hash);
    });
  }

  it('gives the IR the TypeScript pass gives', () => {
    const sources = librarySourceTexts('demos/nl/derivative.nl-lib');
    const elm = ask({ task: 'compile', sources, mooi, options: { directions: 2 } });
    expect(elm.ir).toEqual(JSON.parse(JSON.stringify(compileLibrary(sources, { directions: 2 }).ir)));
  });

  // Each thing with no derivative, and a pipeline that uses one, and a
  // pipeline that uses that; the rest compiles.
  it('refuses what has no derivative, by name and with the reason', () => {
    const sources = [`Point <: (x, y : Real)
Pair <: (p, q : Point)

ReadImage :: (img : Real) : Point >> Point

Double : Point >> Point
    ∀ (x, y)
        >> (x × 2, y × 2)

Sum : Point >> Point
    ⇒ GroupBy (@x) → ReduceBy (@x; y ⊕ +)

Product : Point >> Point
    ⇒ GroupBy (@x) → ReduceBy (@x; y ⊕ ×)

Image : Point >> Point
    ⇒ Double → ReadImage (1)

Both : Point >> Point
    ⇒ DupCat (Double, Sum)

Zipped : Point >> Pair
    ⇒ DupZip (Double, Sum)

UsesImage : Point >> Point
    ⇒ Double → Image

UsesThat : Point >> Point
    ⇒ UsesImage → Double
`];
    const elm = ask({ task: 'compile', sources, mooi, options: { directions: 2 } });
    expect(elm.unsupported).toEqual([
      { name: 'Product', reason: 'no derivative: a ReduceBy by an operator other than + is not a reduction field by field' },
      { name: 'Image', reason: "no derivative: 'ReadImage' is the host's, and nobody knows its derivative" },
      { name: 'Zipped', reason: 'no derivative: DupZip joins two tokens end to end, which is not how a token carries its derivatives' },
      { name: 'UsesImage', reason: "no derivative: it uses 'Image', which has none" },
      { name: 'UsesThat', reason: "no derivative: it uses 'UsesImage', which has none" },
    ]);
    expect(elm.ir.processes.map((p) => p.name)).toEqual(['Double', 'Sum', 'Both']);
    expect(elm.ir.host).toEqual([]);
    const ts = compileLibrary(sources, { directions: 2 });
    expect(elm.unsupported).toEqual(ts.unsupported);
    expect(elm.source).toBe(ts.source);
  });
});

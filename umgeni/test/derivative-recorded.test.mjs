// A library compiled as its own derivative (Umgeni.Pass.Derivative): the
// generated JavaScript is held to hashes recorded here (they were the
// TypeScript compiler's too, while there was one), and what has no
// derivative is refused by name, with the reason. That the derivative is
// right is umgeni/test/derivative-pass.test.ts's business.
import { createHash } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { library, mooi } from './sources.mjs';

const hashOf = (source) => createHash('sha256').update(source).digest('hex').slice(0, 16);

// The two libraries the demos compile as derivatives, each in a few
// directions and in many, and one with processes that have none: the
// generated JavaScript's hash.
const RECORDED = [
  ['derivative.nl-lib', 2, '6f13a364a52ec0c9'],
  ['derivative.nl-lib', 8, 'eb37d6b651387832'],
  ['derivative.nl-lib', 64, 'ccd04371d8596f12'],
  ['hinting.nl-lib', 2, 'f873977f9b39519c'],
  ['hinting.nl-lib', 8, '1dbcf450057ec916'],
  ['samples.nl-lib', 2, '48470f0de5682c83'],
];

describe.skipIf(!hasElm)('a library as its own derivative', () => {
  for (const [lib, directions, hash] of RECORDED) {
    it(`${lib} in ${directions} directions is the JavaScript that is recorded`, () => {
      const compiled = ask({ task: 'compile', sources: library(lib), mooi, options: { directions } });
      expect(hashOf(compiled.source)).toBe(hash);
    });
  }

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
    const compiled = ask({ task: 'compile', sources, mooi, options: { directions: 2 } });
    expect(compiled.unsupported).toEqual([
      { name: 'Product', reason: 'no derivative: a ReduceBy by an operator other than + is not a reduction field by field' },
      { name: 'Image', reason: "no derivative: 'ReadImage' is the host's, and nobody knows its derivative" },
      { name: 'Zipped', reason: 'no derivative: DupZip joins two tokens end to end, which is not how a token carries its derivatives' },
      { name: 'UsesImage', reason: "no derivative: it uses 'Image', which has none" },
      { name: 'UsesThat', reason: "no derivative: it uses 'UsesImage', which has none" },
    ]);
    expect(compiled.ir.processes.map((p) => p.name)).toEqual(['Double', 'Sum', 'Both']);
    expect(compiled.ir.host).toEqual([]);
  });
});

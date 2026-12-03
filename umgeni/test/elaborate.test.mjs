// Elaboration: what is beyond the compiler, or wrong, is refused process by
// process and by name, with the reason, and the rest compiles. (That what
// does compile is right is for the other tests: the generated code of
// every library is held to a recording, and to the interpreter.)
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { gezira, mooi } from './sources.mjs';

describe.skipIf(!hasElm)('elaboration', () => {
  it('refuses a process it cannot compile, with the reason, and compiles the rest', () => {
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
    const elaborated = ask({ task: 'elaborate', sources, mooi });
    expect(elaborated.unsupported).toEqual([
      {"name": "UnknownOperator", "reason": "unknown operator ⊛"},
      {"name": "UnknownStage", "reason": "pipeline 'UnknownStage' references unknown process 'Nowhere'"},
      {"name": "Misfit", "reason": "a '>>' value does not fit the output type"},
      {"name": "NoSuchState", "reason": "'z' =' must update a state binding declared before ∀"},
      {"name": "NoSuchField", "reason": "no field '.z'"},
      {"name": "SortsByNothing", "reason": "type 'Point' has no field '.z'"},
      {"name": "AfterForward", "reason": "'AfterForward' in 'AfterForward': statements follow a mid-stream ⇒"},
      {"name": "UsesBroken", "reason": "uses 'UnknownOperator', which did not compile"},
      {"name": "UsesThat", "reason": "uses 'UsesBroken', which did not compile"},
    ]);
    expect(elaborated.ir.processes.map((p) => p.name)).toEqual(['Swap', 'Twice']);
  });

  it('says so when a ⇒ in the middle of a stream is given a GroupBy', () => {
    const nile = 'K : Point >> Point\n    ∀ p\n        >> p\n\nM : Point >> Point\n    ∀ p\n        if p.x > 0\n            ⇒ GroupBy (@x) → K\n        else\n            >> p\n';
    expect(ask({ task: 'elaborate', sources: [gezira('types.nl'), nile], mooi }).unsupported).toEqual([
      { name: 'M', reason: 'a ⇒ in the middle of a stream takes processes by name, not GroupBy or ReduceBy' },
    ]);
  });

  it('says so when a program names a type nobody declared', () => {
    expect(() => ask({ task: 'elaborate', sources: ['Odd <: (a : Missing)\n'], mooi })).toThrow(/unknown type 'Missing'/);
  });
});

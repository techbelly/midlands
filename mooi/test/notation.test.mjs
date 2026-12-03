// Notations: a file declares its letters and how it writes the language it
// is about, and from then on writes that language between ⟦ and ⟧.
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../../umgeni/umgeni.mjs';
import { read } from '../../umgeni/test/sources.mjs';

const LEGEND = `
m, n ∈ Number
a, b ∈ Sum

⟦ n ⟧     = num{value: n}
⟦ x ⟧     = x{}
⟦ a + b ⟧ = add{left: a, right: b}
`;
const answers = (source, calls) => ask({ task: 'mooi', source, calls }).map((said) => said.value ?? said);
const refusal = (source) => () => ask({ task: 'mooi', source, calls: [] });
const num = (value) => ({ kind: 'num', value });
const x = { kind: 'x' };
const add = (left, right) => ({ kind: 'add', left, right });

describe.skipIf(!hasElm)('mooi notations', () => {
  it('a notation stands for its node, in a pattern and in an expression', () => {
    const source = `${LEGEND}
size ⟦ n ⟧     = 1
size ⟦ x ⟧     = 1
size ⟦ a + b ⟧ = size a + size b
swap ⟦ a + b ⟧ = ⟦ b + a ⟧
`;
    expect(answers(source, [['size', [add(num(2), add(x, x))]], ['swap', [add(num(2), x)]]])).toEqual([3, add(x, num(2))]);
  });

  it('a place takes any letter of its kind, a letter with a number after it, or a number', () => {
    const source = `${LEGEND}
value ⟦ m ⟧         = m
left ⟦ a1 + a2 ⟧    = a1
isZero ⟦ 0 ⟧        = true
isZero _            = false
three _             = ⟦ 3 ⟧
`;
    expect(answers(source, [['value', [num(7)]], ['left', [add(x, num(1))]], ['isZero', [num(0)]], ['isZero', [num(4)]], ['three', [0]]])).toEqual([7, x, true, false, num(3)]);
  });

  it('the example written with notations answers as the one written with nodes', () => {
    const tree = add(add({ kind: 'mul', left: x, right: x }, { kind: 'mul', left: num(3), right: x }), { kind: 'mul', left: num(1), right: num(0) });
    const calls = [['value', [tree, 5]], ['program', [tree]], ['slope', [tree, 5]], ['simpler', [tree]]];
    expect(answers(read('mooi/examples/notation/arithmetic.mooi'), calls)).toEqual(answers(read('mooi/examples/arithmetic.mooi'), calls));
  });

  it('refuses a letter of the wrong kind', () => {
    expect(refusal(`${LEGEND}size ⟦ a + n ⟧ = 1\n`)).toThrow(/nothing has said what ⟦ a \+ n ⟧ stands for/);
  });

  it('says so when a letter was never declared', () => {
    expect(refusal(`${LEGEND}size ⟦ y ⟧ = 1\n`)).toThrow(/'y' is no letter of this file/);
  });

  it('refuses a notation whose right side names what is not a place', () => {
    expect(refusal('⟦ a + b ⟧ = add{left: a, right: b}\n')).toThrow(/'a' in it, which is not a letter between the brackets/);
  });

  it('refuses a use that two notations fit', () => {
    expect(refusal(`${LEGEND}⟦ m ⟧ = other{value: m}\nsize ⟦ n ⟧ = 1\n`)).toThrow(/could be any of ⟦ n ⟧, ⟦ m ⟧/);
  });

  it('refuses a letter that is not a name', () => {
    expect(refusal('a, 3 ∈ Sum\n')).toThrow(/3 cannot be a letter/);
  });
});

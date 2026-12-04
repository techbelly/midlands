// Notations: a file declares its letters and how it writes the language it
// is about, and from then on writes that language between ⟦ and ⟧.
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../../umgeni/umgeni.mjs';
import { read } from '../../umgeni/test/sources.mjs';

const LEGEND = `
m, n ∈ Number
a, b ∈ Sum

Sum ::=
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

  it('under a heading, each indented line is a clause of the name the heading gives', () => {
    const source = `${LEGEND}
size : Sum → Number
  ⟦ n ⟧     = 1
  ⟦ x ⟧     = 1

  -- a sum is as big as its two sides
  ⟦ a + b ⟧ =
    size a + size b

sign : Number → Text
  n
    | n < 0     = "less"
    | otherwise = "not less"
twice n = n * 2
`;
    const calls = [['size', [add(num(2), add(x, x))]], ['sign', [-1]], ['sign', [1]], ['twice', [4]]];
    expect(answers(source, calls)).toEqual([3, 'less', 'not less', 8]);
  });

  it('a parameter in the heading is left out of the clauses, and is in scope in each', () => {
    const source = `${LEGEND}
scaled (by : Number) : Sum → Number
  ⟦ n ⟧     = n * by
  ⟦ x ⟧     = by
  ⟦ a + b ⟧ = scaled by a + scaled by b
`;
    expect(answers(source, [['scaled', [10, add(num(2), x)]]])).toEqual([30]);
  });

  it('a heading may have several parameters', () => {
    const source = `${LEGEND}
between (low : Number) (high : Number) : Sum → Text
  ⟦ n ⟧
    | n < low   = "under"
    | n > high  = "over"
    | otherwise = "within"
  _ = "not a number"
`;
    expect(answers(source, [['between', [1, 5, num(7)]], ['between', [1, 5, num(3)]], ['between', [1, 5, x]]])).toEqual(['over', 'within', 'not a number']);
  });

  it('refuses clauses that take more or fewer arguments than their heading says', () => {
    expect(refusal('double : Number → Number → Number\n  n = n * 2\n')).toThrow(/the heading of 'double' says it takes 2, and its clauses take 1/);
    expect(refusal('double : Number → Number\ndouble n m = n * 2\n')).toThrow(/the heading of 'double' says it takes 1, and its clauses take 2/);
    expect(refusal('scaled (by : Number) : Number\n  n = n * by\n')).toThrow(/the heading of 'scaled' says it takes 1, and its clauses take 2/);
  });

  it('refuses a heading whose kind is a letter or two from one the text sets out', () => {
    const legend = 'n ∈ Number\ne ∈ Expression\n\nExpression ::=\n  ⟦ n ⟧ = num{value: n}\n  ⟦ - e ⟧ = neg{of: e}\n';
    // Mistyped, the kind would be one the text says nothing of, and the missing equation would pass.
    expect(refusal(`${legend}size : Expresion → Number\n  ⟦ n ⟧ = 1\n`)).toThrow(/the heading of 'size' says Expresion, and the kind set out here is Expression/);
    expect(refusal(`${legend}size : Number → Expressoin → Number\n  m ⟦ n ⟧ = 1\n`)).toThrow(/says Expressoin, and the kind set out here is Expression/);
    // A plural is another kind, for the reader; so is a name that is not near.
    expect(refusal(`${legend}sizes : Expressions → Number\n  es = length es\n`)).not.toThrow();
    expect(refusal(`${legend}depth : Environment → Number\n  ρ = 1\n`)).not.toThrow();
    // Spelled as it is set out, it is held to its ways of writing.
    expect(refusal(`${legend}size : Expression → Number\n  ⟦ n ⟧ = 1\n`)).toThrow(/'size' has no equation for ⟦ - e ⟧/);
  });

  it('refuses a table with no equation for one of the ways of writing its kind', () => {
    const table = `${LEGEND}
size : Sum → Number
  ⟦ n ⟧ = 1
  ⟦ x ⟧ = 1
`;
    expect(refusal(table)).toThrow(/'size' has no equation for ⟦ a \+ b ⟧/);
    expect(refusal(`${LEGEND}left : Number → Sum → Sum\n  n ⟦ a + b ⟧ = a\n  n ⟦ x ⟧ = ⟦ x ⟧\n`)).toThrow(/'left' has no equation for ⟦ n ⟧/);
  });

  it('takes an equation that fits anything, or anything written one way, as covering it', () => {
    const source = `${LEGEND}
isSum : Sum → Text
  ⟦ a + b ⟧ = "a sum"
  _         = "not a sum"

kind : Sum → Text
  num{value} = "a number"
  x{}        = "x"
  add{}      = "a sum"

depth : Tree → Number
  ⟦ a + b ⟧ = 1 + depth a
  _         = 0
`;
    expect(answers(source, [['isSum', [x]], ['kind', [add(x, x)]], ['depth', [add(add(x, x), x)]]])).toEqual(['not a sum', 'a sum', 2]);
  });

  it('does not take an equation for one number as an equation for every number', () => {
    expect(refusal(`${LEGEND}zero : Sum → Text\n  ⟦ 0 ⟧ = "nought"\n  ⟦ x ⟧ = "x"\n  ⟦ a + b ⟧ = "a sum"\n`)).toThrow(/'zero' has no equation for ⟦ n ⟧/);
  });

  it('counts an argument that is itself a function as one', () => {
    const source = 'twice : (Number → Number) → Number -> Number  -- f, then f again → done\n  f n = f (f n)\nsix = twice (\\n -> n + 2) 2\n';
    expect(answers(source, [['six', []]])).toEqual([6]);
  });

  it('a heading with its clauses at the margin below it is passed over, as before', () => {
    const source = `${LEGEND}
size : Sum → Number
size ⟦ n ⟧ = 1
size _     = 2
`;
    expect(answers(source, [['size', [num(2)]], ['size', [x]]])).toEqual([1, 2]);
  });

  it('refuses a letter of the wrong kind', () => {
    expect(refusal(`${LEGEND}size ⟦ a + n ⟧ = 1\n`)).toThrow(/nothing has said what ⟦ a \+ n ⟧ stands for/);
  });

  it('says so when a letter was never declared', () => {
    expect(refusal(`${LEGEND}size ⟦ y ⟧ = 1\n`)).toThrow(/'y' is no letter of this file/);
  });

  it('refuses a notation whose right side names what is not a place', () => {
    expect(refusal('Sum ::=\n  ⟦ a + b ⟧ = add{left: a, right: b}\n')).toThrow(/'a' in it, which is not a letter between the brackets/);
  });

  it('refuses a notation with a place its right side never names', () => {
    expect(refusal('a, b ∈ Sum\nSum ::=\n  ⟦ a + b ⟧ = double{of: a}\n')).toThrow(/has 'b' between its brackets, and what it stands for has no 'b' in it/);
  });

  it('a letter may stand for several of a kind', () => {
    const source = 'a ∈ Sum\nas ∈ Sum*\nSum ::=\n  ⟦ total ( as ) ⟧ = total{of: as}\ncount ⟦ total ( as ) ⟧ = length as\n';
    expect(answers(source, [['count', [{ kind: 'total', of: [x, x, x] }]]])).toEqual([3]);
  });

  it('refuses a use that two notations fit', () => {
    expect(refusal(`${LEGEND}Other ::=\n  ⟦ m ⟧ = other{value: m}\nsize ⟦ n ⟧ = 1\n`)).toThrow(/could be any of the Sum ⟦ n ⟧, the Other ⟦ m ⟧/);
  });

  it('refuses a letter that is not a name', () => {
    expect(refusal('a, 3 ∈ Sum\n')).toThrow(/3 cannot be a letter/);
  });
});

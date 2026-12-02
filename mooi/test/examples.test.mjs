// The examples in mooi/examples do what their comments say.
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../../umgeni/umgeni.mjs';
import { read } from '../../umgeni/test/sources.mjs';

const num = (value) => ({ kind: 'num', value });
const x = { kind: 'x' };
const add = (left, right) => ({ kind: 'add', left, right });
const mul = (left, right) => ({ kind: 'mul', left, right });
const push = (value) => ({ kind: 'push', value });
const answers = (file, calls) => ask({ task: 'mooi', source: read(`mooi/examples/${file}`), calls }).map((said) => said.value ?? said);

describe.skipIf(!hasElm)('mooi/examples', () => {
  it('arithmetic.mooi: one tree, read with numbers, text, slopes and trees', () => {
    // x * x + (3 + 1 * 0)
    const tree = add(mul(x, x), add(num(3), mul(num(1), num(0))));
    expect(answers('arithmetic.mooi', [['value', [tree, 5]], ['program', [tree]], ['slope', [tree, 5]], ['simpler', [tree]]])).toEqual([
      28,
      '(x * x + (3 + 1 * 0))',
      [28, 10],
      add(mul(x, x), num(3)),
    ]);
  });

  it('stack.mooi: a tree compiled to a stack machine, tidied and run', () => {
    // (2 + 3) * (4 + 1 * 6)
    const tree = mul(add(num(2), num(3)), add(num(4), mul(num(1), num(6))));
    const compiled = [push(2), push(3), { kind: 'add' }, push(4), push(1), push(6), { kind: 'mul' }, { kind: 'add' }, { kind: 'mul' }];
    expect(answers('stack.mooi', [['compile', [tree]], ['settle', [compiled]], ['value', [tree]], ['run', [[{ kind: 'add' }], [1]]]])).toEqual([
      compiled,
      [push(50)],
      50,
      { refused: "nothing on the stack for 'add'" },
    ]);
  });
});

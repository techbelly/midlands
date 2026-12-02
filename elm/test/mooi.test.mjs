// Mooi in Elm against Mooi in TypeScript: the same program, the same
// calls, the same answers (or the same complaint).
import { describe, expect, it } from 'vitest';
import { load } from '../../mooi/src/mooi.ts';
import { prelude } from '../../mooi/src/prelude.ts';
import { ask, hasElm } from '../umgeni.mjs';

const TOY = `
-- Values of a toy language: numbers, variables, + and *, let.
eval num{value} ρ           = value
eval var{name} ρ            = must (lookup name ρ) ("unbound " ++ name)
eval add{left, right} ρ     = eval left ρ + eval right ρ
eval mul{left, right} ρ     = eval left ρ * eval right ρ
eval let{name, value, body} ρ = eval body (bind ρ name (eval value ρ))

-- Constant folding, by clauses: the first that matches wins.
fold add{left, right}            = plus (fold left) (fold right)
fold mul{left, right}            = times (fold left) (fold right)
fold e                           = e
plus num{value: a} num{value: b} = num{value: a + b}
plus num{value: 0} e             = e
plus e num{value: 0}             = e
plus a b                         = add{left: a, right: b}
times num{value: a} num{value: b} = num{value: a * b}
times num{value: 1} e            = e
times e num{value: 1}            = e
times a b                        = mul{left: a, right: b}

-- Lists, guards, lambdas, let with patterns.
sizes [] = []
sizes [x, ...rest] | x > 9 = ["big"] ++ sizes rest
sizes [x, ...rest]         = ["small"] ++ sizes rest
sign x
  | x < 0     = "neg"
  | x == 0    = "zero"
  | otherwise = "pos"
keep e@num{value} | value != 0 = [e]
keep _                         = []
grade x
  | x >= 70 = "first"
  | x >= 60 = "upper second"
grade x | x >= 50 = "lower second"
grade _           = "other"
pairSum xs = let [a, b] = take 2 xs, s = a + b in {sum: s, rest: drop 2 xs}
twice f x = f (f x)
answer = twice (\\x -> x * 2) 10 + 2

-- The rest of the expression language.
orElse x d   = x ?? d
clamp x      = if x < 0 then 0 else if x > 9 then 9 else x
both a b     = a; b
extend r     = {...r, z: 3, kind: "point3"}
greet name   = "hello, " ++ name
describe xs  = fmt "% of % (%)" [length xs, replicate 2 "x", compact xs]
pairs xs ys  = zip (indices xs) ys
field r      = r.f
isNull null  = true
isNull _     = false
tagK scalar{expr} = expr
once         = tick unit
addTo n      = \\x -> x + n
viaAddTo x   = twice (addTo 2) x

-- The prelude, each by itself.
lists xs = { doubled: map (\\x -> x * 2) xs, numbered: mapi (\\x i -> [i, x]) xs, big: filter (\\x -> x > 2) xs
           , first: find (\\x -> x > 2) xs, none: find (\\x -> x > 99) xs, all: all (\\x -> x > 0) xs, any: any (\\x -> x > 3) xs
           , left: foldl (\\a x -> a ++ str x) "" xs, right: foldr (\\x a -> a ++ str x) "" xs
           , sums: zipWith (\\a b -> a + b) xs (reverse xs), flat: concat [xs, [9], xs], twice: concatMap (\\x -> [x, x]) xs
           , len: length xs, head: head xs, third: at xs 2, sum: sum xs, upTo: range 3, has: member 2 xs, lacks: member 7 xs
           , where: indexOf 3 xs, nowhere: indexOf 7 xs, negated: not (head xs), same: id xs }
logic a b = { or: a || b, and: a && b, eq: a == b, ne: a != b }
effects xs = each (\\x -> tick unit) xs; eachi (\\x i -> tick unit) xs; tick unit
`;

const num = (value) => ({ kind: 'num', value });
const v = (name) => ({ kind: 'var', name });
const add = (left, right) => ({ kind: 'add', left, right });
const mul = (left, right) => ({ kind: 'mul', left, right });

const CALLS = [
  ['eval', [add(num(2), mul(v('x'), num(3))), { x: 4 }]],
  ['eval', [{ kind: 'let', name: 'y', value: num(5), body: mul(v('y'), v('y')) }, {}]],
  ['eval', [v('y'), {}]],
  ['fold', [add(num(2), num(3))]],
  ['fold', [mul(num(1), add(v('x'), num(0)))]],
  ['fold', [add(v('x'), mul(num(2), num(3)))]],
  ['sizes', [[3, 12, 9, 10]]],
  ['sizes', ['nope']],
  ['pairSum', [[1, 2, 3]]],
  ['sign', [-2]], ['sign', [0]], ['sign', [5]],
  ['keep', [num(3)]], ['keep', [num(0)]], ['keep', [v('x')]],
  ['grade', [75]], ['grade', [65]], ['grade', [55]], ['grade', [5]],
  ['answer', []],
  ['plus', [num(2), num(3)]],
  ['orElse', [null, 7]], ['orElse', [0, 7]],
  ['both', [1, 2]],
  ['clamp', [-1]], ['clamp', [4]], ['clamp', [12]],
  ['extend', [{ kind: 'point', x: 1 }]],
  ['greet', ['mooi']],
  ['describe', [[1, null, 3]]],
  ['pairs', [['a', 'b'], [7, 8]]],
  ['field', [{ f: 4 }]], ['field', [{ g: 4 }]], ['field', [null]],
  ['isNull', [null]], ['isNull', [0]],
  ['tagK', [{ k: 'scalar', expr: 9 }]],
  ['once', []], ['once', []],
  ['viaAddTo', [1]],
  ['lists', [[1, 2, 3, 4]]],
  ['logic', [0, 'x']], ['logic', ['a', 'a']], ['logic', [null, false]], ['logic', [3, 3]],
  ['effects', [[1, 2, 3]]],
  ['once', []],
];

// The TypeScript Mooi's answer to each call, in the shape the Elm one gives.
function byTypeScript() {
  let ticks = 0;
  const m = load(TOY, {
    ...prelude((msg) => { throw Object.assign(new Error(msg), { refused: true }); }),
    lookup: (name, env) => env[name] ?? null,
    bind: (env, name, value) => ({ ...env, [name]: value }),
    tick: () => ++ticks,
  });
  return CALLS.map(([name, args]) => {
    try {
      const f = m[name];
      const value = typeof f === 'function' ? f(...args) : f;
      return { value: JSON.parse(JSON.stringify(value ?? null)) };
    } catch (e) {
      return e.refused ? { refused: e.message } : { broken: e.message };
    }
  });
}

describe.skipIf(!hasElm)('Mooi in Elm', () => {
  it('answers as Mooi in TypeScript does', async () => {
    const elm = await ask({ task: 'mooi', source: TOY, calls: CALLS });
    const ts = byTypeScript();
    expect(elm.length).toBe(CALLS.length);
    CALLS.forEach(([name, args], i) => expect(elm[i], `${name} ${JSON.stringify(args)}`).toEqual(ts[i]));
  });

  it('refuses clauses of one name with different arities', async () => {
    await expect(ask({ task: 'mooi', source: 'f x = 1\nf x y = 2\n', calls: [] })).rejects.toThrow(/differ in arity/);
  });
});

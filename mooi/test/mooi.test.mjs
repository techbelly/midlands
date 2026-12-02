// Mooi: one program that uses the whole language and its prelude, calls of
// its definitions, and what each comes to.
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../../umgeni/umgeni.mjs';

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
once         = tick ()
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
effects xs = each (\\x -> tick ()) xs; eachi (\\x i -> tick ()) xs; tick ()
`;

const num = (value) => ({ kind: 'num', value });
const v = (name) => ({ kind: 'var', name });
const add = (left, right) => ({ kind: 'add', left, right });
const mul = (left, right) => ({ kind: 'mul', left, right });

// Each call, and what it comes to: a value, or a refusal (the program's own
// `fail`), or a complaint that something is broken.
const CALLS = [
  ['eval', [add(num(2), mul(v('x'), num(3))), { x: 4 }], {"value": 14}],
  ['eval', [{ kind: 'let', name: 'y', value: num(5), body: mul(v('y'), v('y')) }, {}], {"value": 25}],
  ['eval', [v('y'), {}], {"refused": "unbound y"}],
  ['fold', [add(num(2), num(3))], {"value": {"kind": "num", "value": 5}}],
  ['fold', [mul(num(1), add(v('x'), num(0)))], {"value": {"kind": "var", "name": "x"}}],
  ['fold', [add(v('x'), mul(num(2), num(3)))], {"value": {"kind": "add", "left": {"kind": "var", "name": "x"}, "right": {"kind": "num", "value": 6}}}],
  ['sizes', [[3, 12, 9, 10]], {"value": ["small", "big", "small", "big"]}],
  ['sizes', ['nope'], {"broken": "Mooi: no clause of 'sizes' matches (nope)"}],
  ['pairSum', [[1, 2, 3]], {"value": {"sum": 3, "rest": [3]}}],
  ['sign', [-2], {"value": "neg"}],
  ['sign', [0], {"value": "zero"}],
  ['sign', [5], {"value": "pos"}],
  ['keep', [num(3)], {"value": [{"kind": "num", "value": 3}]}],
  ['keep', [num(0)], {"value": []}],
  ['keep', [v('x')], {"value": []}],
  ['grade', [75], {"value": "first"}],
  ['grade', [65], {"value": "upper second"}],
  ['grade', [55], {"value": "lower second"}],
  ['grade', [5], {"value": "other"}],
  ['answer', [], {"value": 42}],
  ['plus', [num(2), num(3)], {"value": {"kind": "num", "value": 5}}],
  ['orElse', [null, 7], {"value": 7}],
  ['orElse', [0, 7], {"value": 0}],
  ['both', [1, 2], {"value": 2}],
  ['clamp', [-1], {"value": 0}],
  ['clamp', [4], {"value": 4}],
  ['clamp', [12], {"value": 9}],
  ['extend', [{ kind: 'point', x: 1 }], {"value": {"kind": "point3", "x": 1, "z": 3}}],
  ['greet', ['mooi'], {"value": "hello, mooi"}],
  ['describe', [[1, null, 3]], {"value": "3 of x,x (1,3)"}],
  ['pairs', [['a', 'b'], [7, 8]], {"value": [[0, 7], [1, 8]]}],
  ['field', [{ f: 4 }], {"value": 4}],
  ['field', [{ g: 4 }], {"value": null}],
  ['field', [null], {"broken": "Mooi: '.f' of null"}],
  ['isNull', [null], {"value": true}],
  ['isNull', [0], {"value": false}],
  ['tagK', [{ kind: 'scalar', expr: 9 }], {"value": 9}],
  ['once', [], {"value": 1}],
  ['once', [], {"value": 1}],
  ['viaAddTo', [1], {"value": 5}],
  ['lists', [[1, 2, 3, 4]], {"value": {"doubled": [2, 4, 6, 8], "numbered": [[0, 1], [1, 2], [2, 3], [3, 4]], "big": [3, 4], "first": 3, "none": null, "all": true, "any": true, "left": "1234", "right": "4321", "sums": [5, 5, 5, 5], "flat": [1, 2, 3, 4, 9, 1, 2, 3, 4], "twice": [1, 1, 2, 2, 3, 3, 4, 4], "len": 4, "head": 1, "third": 3, "sum": 10, "upTo": [0, 1, 2], "has": true, "lacks": false, "where": 2, "nowhere": null, "negated": false, "same": [1, 2, 3, 4]}}],
  ['logic', [0, 'x'], {"value": {"or": "x", "and": 0, "eq": false, "ne": true}}],
  ['logic', ['a', 'a'], {"value": {"or": "a", "and": "a", "eq": true, "ne": false}}],
  ['logic', [null, false], {"value": {"or": false, "and": null, "eq": false, "ne": true}}],
  ['logic', [3, 3], {"value": {"or": 3, "and": 3, "eq": true, "ne": false}}],
  ['effects', [[1, 2, 3]], {"value": 8}],
  ['once', [], {"value": 1}],
];

describe.skipIf(!hasElm)('Mooi', () => {
  const answers = ask({ task: 'mooi', source: TOY, calls: CALLS.map(([name, args]) => [name, args]) });
  CALLS.forEach(([name, args, expected], i) => {
    it(`${name} ${JSON.stringify(args)}`, () => expect(answers[i]).toEqual(expected));
  });

  it('refuses clauses of one name with different arities', () => {
    expect(() => ask({ task: 'mooi', source: 'f x = 1\nf x y = 2\n', calls: [] })).toThrow(/differ in arity/);
  });
});

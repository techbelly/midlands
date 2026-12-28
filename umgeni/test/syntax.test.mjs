import { createHash } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { gezira, mooi, read } from './sources.mjs';

const hashOf = (source) => createHash('sha256').update(source).digest('hex').slice(0, 16);

const ODD = [
  'P : Real >> Real\n    ⇒ SortBy → K\n',
  'P : Real >> Real\n    ⇒ SortBy (@x, @y) → K\n',
  'P : Point >> Point\n    ⇒ SortBy (@x) → Reverse\n',
  'P : Real >> Real\n    ⇒ Reverse (K) → K\n',
  'P : Real >> Real\n    ⇒ DupCat (K) → K\n',
  'P : Real >> Real\n    ⇒ DupCat (K → K, K) → K\n',
  'P : Real >> Real\n    ⇒ DupCat (K, 3) → K\n',
  'P : Real >> Real\n    ⇒ DupZip (K, K, K)\n',
  'P : Real >> Real\n    ⇒ DupZip (K, (→))\n',
  'P : Point >> Point\n    ⇒ GroupBy (@x) → Reverse\n',
  'P : Point >> Point\n    ⇒ GroupBy (@x) → DupCat ((→), (→))\n',
  'P : Point >> Point\n    ⇒ GroupBy (@y) → ReduceBy (@y; x ⊕ -)\n',
  'P : Real >> Real\n    ⇒ Nobody → K\n',
  'P : Real >> Real\n    ⇒ K (K → K)\n',
];

describe.skipIf(!hasElm)("Nile's own stages, written oddly", () => {
  const outcome = (pipeline) => {
    try {
      const { source, unsupported } = ask({ task: 'compile', sources: [gezira('types.nl'), `K : Real >> Real\n    ∀ v\n        >> v\n${pipeline}`], mooi });
      return { made: hashOf(source), unsupported };
    } catch (error) {
      return { error: error.message };
    }
  };
  for (const pipeline of ODD) {
    it(`${pipeline.split('⇒ ')[1].trim()}`, () => expect(outcome(pipeline)).toMatchSnapshot());
  }
  it('are mostly refused', () => {
    expect(ODD.filter((pipeline) => outcome(pipeline).unsupported?.length > 0).length).toBeGreaterThan(8);
  });
});

// A .mooi file's `⟦ Nile ⟧ = node{…}` lines: as written, the kind, and the fields given outright.
const legend = (file) =>
  [...read(`umgeni/meaning/${file}.mooi`).matchAll(/^\s*⟦([^⟧]*)⟧\s*=\s*(\w+)\{([^\n]*)\}/gm)].map(([, written, kind, fields]) => ({
    written: written.trim().split(/\s+/).join(' '),
    kind,
    fixed: Object.fromEntries([...fields.matchAll(/(\w+): (null|true|false|"[^"]*")/g)].map(([, field, value]) => [field, JSON.parse(value)])),
  }));

// The node a piece of Nile parses to: a ∀'s first statement, what a >> sends, a ⇒'s first stage.
const statement = (nile) => (kernel) => parsedKernel(`    ∀ v\n        ${nile.split('\n').join('\n        ')}\n`).forAlls[0].body[0];
const expression = (nile) => () => parsedKernel(`    ∀ v\n        >> ${nile}\n`).forAlls[0].body[0].exprs[0];
const stage = (nile) => () => parsedKernel(`    ⇒ ${nile}\n`).prologue[0].pipeline[0];
const parsedKernel = (body) => ask({ task: 'parse', sources: [gezira('types.nl'), `K : Real >> Real\n${body}`] }).at(-1).decls[0];
const SAMPLES = {
  'K : T prologue arms epilogue': () => parsedKernel('    s = 0\n    ∀ v\n        >> v\n    >> s\n'),
  'K ( params ) : T prologue arms epilogue': () =>
    ask({ task: 'parse', sources: [gezira('types.nl'), 'K (m : Real) : Real >> Real\n    ∀ v\n        >> v + m\n'] }).at(-1).decls[0],
  'A >> B': () => parsedKernel('    ∀ v\n        >> v\n').type,
  '∀ p body': () => parsedKernel('    ∀ v\n        >> v\n').forAlls[0],
  'x = e': statement('y = v'),
  'x : T = e': statement('y : Real = v'),
  'p = e': statement('(p, q) = v'),
  "x' = e": statement("s' = v"),
  '>> es': statement('>> v'),
  '<< es': statement('<< v'),
  'if c yes': statement('if v < 0\n    >> v'),
  'if c yes else no': statement('if v < 0\n    >> v\nelse\n    >> 0'),
  '⇒ pipeline': statement('⇒ K → (→)'),
  n: expression('3'),
  x: expression('v'),
  'a op b': expression('v + 1'),
  'op a': expression('-v'),
  '{ cases, e }': expression('{1 if v < 0, 2}'),
  '( es )': expression('(v, v)'),
  'e . f': expression('v.x'),
  'e : T': expression('(v : Real)'),
  '(→)': stage('(→)'),
  S: stage('K'),
  'S ( args )': stage('K (1)'),
  'GroupBy ( keys )': stage('GroupBy (@x)'),
  'GroupBy stable ( keys )': stage('GroupBy stable (@x)'),
  'ReduceBy ( keys ; fields )': stage('ReduceBy (@x; y ⊕ +)'),
  'SortBy ( @ f )': stage('SortBy (@x)'),
  Reverse: stage('Reverse'),
  'DupCat ( l , r )': stage('DupCat (K, K)'),
  'DupZip ( l , r )': stage('DupZip (K, K)'),
  pipeline: () => stage('DupCat (K → K, K)')().args[0],
};

describe.skipIf(!hasElm)('syntax.mooi, which says how the equations write Nile', () => {
  for (const { written, kind, fixed } of legend('syntax')) {
    it(`⟦ ${written} ⟧ is a ${kind}`, () => {
      expect(SAMPLES[written], 'a piece of real Nile to try it on').toBeDefined();
      expect(SAMPLES[written]()).toMatchObject({ kind, ...fixed });
    });
  }
});

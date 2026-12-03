// The candidate notation for Nile's equations (umgeni/meaning/notation/):
// the same meaning written with the Nile on the page. Read in place of
// the originals they must compile every library to exactly what is
// recorded, and interpret as the originals do. And the legend they
// share (syntax.mooi) must be true: each piece of Nile it shows must be the
// node it says.
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { gezira, geziraWhole, libraries, library, mooi, read } from './sources.mjs';

const recorded = JSON.parse(readFileSync(new URL('../../tools/corpus.json', import.meta.url), 'utf8'));
const hashOf = (source) => createHash('sha256').update(source).digest('hex').slice(0, 16);
const FILES = ['nile', 'pipelines'];
// syntax.mooi says how the others write Nile, and is read before each.
const syntax = read('umgeni/meaning/notation/syntax.mooi');
const candidate = { ...mooi, ...Object.fromEntries(FILES.map((name) => [name, `${syntax}\n${read(`umgeni/meaning/notation/${name}.mooi`)}`])) };

describe.skipIf(!hasElm)("Nile's equations with the Nile on the page", () => {
  for (const name of libraries) {
    it(`compile ${name} to what is recorded`, () => {
      expect(hashOf(ask({ task: 'compile', sources: library(name), mooi: candidate }).source)).toBe(recorded[name]);
    });
  }
  it('compile gezira whole to what is recorded', () => {
    expect(hashOf(ask({ task: 'compile', sources: geziraWhole(), mooi: candidate }).source)).toBe(recorded.gezira);
  });

  it('interpret as the equations they stand beside do', () => {
    const sources = ['types.nl', 'bezier.nl', 'rasterize.nl'].map(gezira);
    const curve = [[2.5, 9.25, 7, -1.5, 12.75, 8.5], [12.75, 8.5, 7.6, 8.9, 2.5, 9.25]];
    const runs = [
      { process: 'DecomposeBeziers', input: curve },
      { process: 'TransformBeziers', params: [1, 0.5, 0, 1, 2, 3], input: curve },
      { process: 'CombineEdgeSamples', input: [[3.5, 2.5, 0.25, 0.5], [5.5, 2.5, -0.25, -0.5], [1.5, 4.5, 0.5, 1]] },
    ];
    expect(ask({ task: 'interpret', sources, mooi: candidate, runs })).toEqual(ask({ task: 'interpret', sources, mooi, runs }));
  });
});

// Each line of a legend, `⟦ Nile ⟧ = node{field: …}`, with the node's kind
// and the fields it says are null, true or false.
const legend = (file) =>
  [...read(`umgeni/meaning/notation/${file}.mooi`).matchAll(/^⟦([^⟧]*)⟧\s*=\s*(\w+)\{([^\n]*)\}/gm)].map(([, written, kind, fields]) => ({
    written: written.trim().split(/\s+/).join(' '),
    kind,
    fixed: Object.fromEntries([...fields.matchAll(/(\w+): (null|true|false)\b/g)].map(([, field, value]) => [field, JSON.parse(value)])),
  }));

// A piece of real Nile for each entry, and where in its syntax tree the
// piece is. A statement is tried as the first of a ∀'s body, an expression
// as what a `>>` sends, a stage as the first of a ⇒.
const statement = (nile) => (kernel) => parsedKernel(`    ∀ v\n        ${nile.split('\n').join('\n        ')}\n`).forAlls[0].body[0];
const expression = (nile) => () => parsedKernel(`    ∀ v\n        >> ${nile}\n`).forAlls[0].body[0].exprs[0];
const stage = (nile) => () => parsedKernel(`    ⇒ ${nile}\n`).prologue[0].pipeline[0];
const parsedKernel = (body) => ask({ task: 'parse', sources: [gezira('types.nl'), `K : Real >> Real\n${body}`] }).at(-1).decls[0];
const SAMPLES = {
  'K : A >> B prologue arms flush': () => parsedKernel('    s = 0\n    ∀ v\n        >> v\n    >> s\n'),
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
  '@ f': () => stage('SortBy (@x)')().args[0],
};

describe.skipIf(!hasElm)('syntax.mooi, which says how the equations write Nile', () => {
  for (const { written, kind, fixed } of legend('syntax')) {
    it(`⟦ ${written} ⟧ is a ${kind}`, () => {
      expect(SAMPLES[written], 'a piece of real Nile to try it on').toBeDefined();
      expect(SAMPLES[written]()).toMatchObject({ kind, ...fixed });
    });
  }
});

// The Nile parser: source text to a syntax tree, which is plain data.
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { gezira, geziraWhole, libraries, library, roda } from './sources.mjs';

// One source's syntax tree. Prefix and outfix operators must be known
// before they are used, so a source that uses gezira's is parsed after
// gezira's types.nl, which defines them.
const parsed = (source, afterTypes = false) => ask({ task: 'parse', sources: afterTypes ? [gezira('types.nl'), source] : [source] }).at(-1);

describe.skipIf(!hasElm)('the parser', () => {
  it('reads all of gezira', () => {
    const names = ask({ task: 'parse', sources: geziraWhole() }).flatMap((m) => m.decls.filter((d) => d.kind === 'process').map((d) => d.name));
    expect(names).toContain('DecomposeBeziers');
    expect(names).toContain('StrokeBezierPath');
    expect(names.length).toBeGreaterThan(50);
  });

  it('reads every library the demos compile', () => {
    for (const name of libraries) expect(ask({ task: 'parse', sources: library(name) }).length, name).toBeGreaterThan(2);
  });

  it('knows the operators types.nl defines, by where their operands go', () => {
    const ops = ask({ task: 'parse', sources: [gezira('types.nl')] })[0].decls.filter((d) => d.kind === 'opDef');
    const of = (fixity) => ops.filter((d) => d.fixity === fixity).map((d) => d.op);
    expect(of('prefix')).toEqual(['¬', '^']);
    expect(of('outfix')).toEqual(['|', '‖']);
    for (const op of ['?', '%', '◁', '▷', '~', '⊕', '=#', '≠#', '≠*', '?*', '∙', '⟂', '⊗']) expect(of('infix'), `infix ${op}`).toContain(op);
  });
});

describe.skipIf(!hasElm)('the syntax tree', () => {
  it('builds a simple kernel', () => {
    const src = 'TransformBeziers (M : Matrix) : Bezier >> Bezier\n    ∀ (A, B, C)\n        >> (M ⊗ A, M ⊗ B, M ⊗ C)\n';
    const module = parsed(src, true);
    expect(module.decls[0]).toEqual({
      kind: 'process',
      name: 'TransformBeziers',
      params: [{ names: ['M'], type: { kind: 'namedType', name: 'Matrix' } }],
      type: {
        kind: 'streamType',
        input: { kind: 'namedType', name: 'Bezier' },
        output: { kind: 'namedType', name: 'Bezier' },
      },
      prologue: [],
      forAlls: [{
        kind: 'forAll',
        pattern: {
          kind: 'tuplePat',
          elements: [
            { kind: 'varPat', name: 'A' },
            { kind: 'varPat', name: 'B' },
            { kind: 'varPat', name: 'C' },
          ],
        },
        cons: null,
        consKey: null,
        scan: null,
        body: [
          {
            kind: 'out',
            exprs: [
              {
                kind: 'tuple',
                elements: ['A', 'B', 'C'].map((v) => ({
                  kind: 'binOp',
                  op: '⊗',
                  left: { kind: 'var', name: 'M' },
                  right: { kind: 'var', name: v },
                })),
              },
            ],
          },
        ],
      }],
      flush: [],
    });
  });

  it('parses windowed arms, scan clauses, and GroupBy/ReduceBy stages', () => {
    const src = [
      'W : Real >> Real',
      '    ∀ p ∷ q',
      '        >> p + q',
      '    ∀ p ∷ ∅',
      '        >> p',
      'S : Real >> Real',
      '    ∀ (x, y, a, h) with H = +[ h ] by @y',
      '        >> H + a',
      'P : Real >> Real',
      '    ⇒ GroupBy (@y, @x) → ReduceBy (@y, @x; a ⊕ +, h ⊕ ◁) → W',
      'Q : Real >> Real',
      '    ⇒ GroupBy stable (@y) → W',
    ].join('\n');
    const module = parsed(src);
    const [w, s, p, q] = module.decls;
    expect(w.forAlls).toHaveLength(2);
    expect(w.forAlls[0].cons).toEqual({ kind: 'varPat', name: 'q' });
    expect(w.forAlls[1].cons).toBe('end');
    expect(s.forAlls[0].scan).toMatchObject({ name: 'H', op: '+', keys: ['y'] });
    expect(p.prologue[0].pipeline[0]).toEqual({ kind: 'groupBy', keys: ['y', 'x'], stable: false });
    expect(p.prologue[0].pipeline[1]).toEqual({
      kind: 'reduceBy',
      keys: ['y', 'x'],
      fields: [{ name: 'a', op: '+' }, { name: 'h', op: '◁' }],
    });
    expect(q.prologue[0].pipeline[0]).toEqual({ kind: 'groupBy', keys: ['y'], stable: true });
  });

  it('parses conditional expressions with cases', () => {
    const src = 'K : Real >> Real\n    ∀ a\n        >> {1 if a < 0, 2 if a = 0, 3}\n';
    const module = parsed(src);
    const kernel = module.decls[0];
    const out = kernel.forAlls[0].body[0];
    expect(out.exprs[0].kind).toBe('cond');
    expect(out.exprs[0].cases).toHaveLength(2);
    expect(out.exprs[0].otherwise).toEqual({ kind: 'num', value: 3 });
  });

  it('distinguishes decl from primed assignment', () => {
    const src = "K : Real >> Real\n    s = 0\n    ∀ a\n        s' = s + a\n    >> s\n";
    const module = parsed(src);
    const kernel = module.decls[0];
    expect(kernel.prologue[0]).toEqual({
      kind: 'decl', name: 's', type: null, value: { kind: 'num', value: 0 },
    });
    expect(kernel.forAlls[0].body[0].kind).toBe('assign');
    expect(kernel.forAlls[0].body[0].name).toBe('s');
    expect(kernel.flush[0].kind).toBe('out');
  });

  it('parses feedback (<<) and forwarding (⇒), including inside if-branches', () => {
    const src = [
      'K (o : Real) : Bezier >> Bezier',
      '    ∀ Z',
      '        if o < 0',
      '            ⇒ K (o) → (→)',
      '        else',
      '            << (Z, Z, Z)',
    ].join('\n');
    const module = parsed(src);
    const kernel = module.decls[0];
    const ifStatement = kernel.forAlls[0].body[0];
    expect(ifStatement.kind).toBe('if');
    expect(ifStatement.then[0].kind).toBe('forward');
    expect(ifStatement.then[0].pipeline).toEqual([
      { kind: 'stageApp', name: 'K', args: [{ kind: 'var', name: 'o' }] },
      { kind: 'identityPipeline' },
    ]);
    expect(ifStatement.else[0].kind).toBe('in');
  });

  it('parses higher-order pipeline arguments', () => {
    const src = [
      'F (t : Texture) : Texture',
      '    ⇒ DupZip (Points → t, Weights) → Sum (4)',
    ].join('\n');
    const module = parsed(src);
    const fwd = module.decls[0].prologue[0];
    expect(fwd.pipeline[0].args[0]).toEqual({
      kind: 'pipelineArg',
      elements: [{ kind: 'stageRef', name: 'Points' }, { kind: 'stageRef', name: 't' }],
    });
    expect(fwd.pipeline[0].args[1]).toEqual({ kind: 'var', name: 'Weights' });
    expect(fwd.pipeline[1]).toEqual({
      kind: 'stageApp', name: 'Sum', args: [{ kind: 'num', value: 4 }],
    });
  });

  it('parses sort-key offsets', () => {
    const src = 'R : Bezier >> CoverageSpan\n    ⇒ D → SortBy (@x) → C\n';
    const module = parsed(src);
    const fwd = module.decls[0].prologue[0];
    expect(fwd.pipeline[1].args[0]).toEqual({ kind: 'offset', field: 'x' });
  });

  it('says which line is not Nile', () => {
    expect(() => parsed('Point <: (x, y : Real)\n\nBroken : Point >> Point\n    ∀ (x, y)\n        >> (x, , y)\n')).toThrow('line 5: this is not Nile: >> (x, , y)');
    expect(() => parsed('K : Real >> Real\n    ∀ a\n        if a < 0\n            >> a\n        else\n            x = = 3\n')).toThrow('line 6: this is not Nile: x = = 3');
    // Lines 2 and 3 are one line to the grammar (a bracket is open): it is named by where it starts.
    expect(() => parsed('K : Real >> Real\n    ⇒ A (1,\n         2 ⇒ 3)\n')).toThrow(/^line 2: this is not Nile/);
    expect(() => parsed('A : Real >> Real\n    ∀ x\n        >> (x\n')).toThrow(/unclosed bracket/);
  });

  it('names the definition whose lines read but do not go together', () => {
    // A statement before the header's block: each line is Nile, the whole is not.
    expect(() => parsed('Good : Real >> Real\n    ∀ a\n        >> a\n\nOdd : Real >> Real\n    ∀ a\n        else\n')).toThrow(/^line 5: the lines of this definition can each be read, but not together: Odd/);
  });
});

describe.skipIf(!hasElm)('comments', () => {
  it('drops -- comments to end of line, including whole-line ones', () => {
    const src = '-- a kernel\nId : Real >> Real -- signature\n    ∀ x -- each\n        >> x\n';
    expect(parsed(src).decls.map((d) => d.name)).toEqual(['Id']);
  });
});

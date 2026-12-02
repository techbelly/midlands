// Node-side tests of the GPU lowering: what a plan looks like, and what is
// refused. Actual GPU execution runs under Deno: the `npm run check:*`
// scripts compare GPU output with the CPU's, and
// notebook/test/gpu-oracle.test.ts holds the CPU to the GPU's recorded answers.

import { describe, expect, it } from 'vitest';
import { gezira, roda } from './sources.js';
import { compileLibrary, LowerError } from '../../runtime/compile.js';

describe('WGSL generation', () => {
  it('formats numbers as valid WGSL f32 literals', () => {
    const src = [
      'K : Real >> Real',
      '    ∀ a',
      '        >> {a × 2 if a < 0.5, -1}',
      '',
      'Ks : Real >> Real',
      '    ⇒ K',
    ].join('\n');
    const shader = compileLibrary([src]).lower('Ks', [1], { appended: 1 }).passes[0].wgsl;
    expect(shader).toContain('2.0');     // integer constants get a decimal
    expect(shader).toContain('(-1.0)');
    expect(shader).toContain('< 0.5');   // conditions stay native bool
    expect(shader).toContain('select('); // guard select, WGSL argument order
  });
});

describe('pipeline lowering (Umgeni.Gpu.Lower)', () => {
  const sources = ['types.nl', 'bezier.nl', 'rasterize.nl', 'texture.nl'].map(gezira);
  const nlSrc = roda('rasterize-parallel.nl');
  const frame = [360, 880];

  it('lowers RasterizeParallel to a plan of two passes from IR alone (golden)', () => {
    const plan = compileLibrary([...sources, nlSrc]).lower('RasterizeParallel', frame, 'coverage');
    expect(plan.passes.map((p) => [p.name, p.over])).toEqual([
      ['DecomposeBeziers', 'tokens'],
      ['WindScan → SpansOf', 'segments'],
    ]);
    expect(plan.grids).toEqual(['G0', 'G1']);
    expect(plan.cells).toBe(360 * 880);
    const [a, b] = plan.passes;
    // Feedback lowered to the per-thread worklist, emit to grid atomics.
    expect(a.wgsl).toContain('atomicAdd(&G0[');
    expect(a.wgsl).toContain('sp0 += 1u;');
    // WGSL reserves the `__` prefix; CSE temporaries must not collide.
    expect(a.wgsl).not.toMatch(/\b__/);
    expect(b.wgsl).not.toMatch(/\b__/);
    expect(b.bindings.map((x) => x.name)).toEqual(['META', 'G0', 'G1', 'COV']);
    expect(a.wgsl).toMatchSnapshot();
    expect(b.wgsl).toMatchSnapshot();
  });

  it('lowers a feedback kernel after the window (RasterizeParallel → ExpandSpans) with a per-point sink', () => {
    const plan = compileLibrary([...sources, nlSrc]).lower('RasterizePixels', frame, 'coverage');
    expect(plan.passes.map((p) => p.name)).toEqual(['DecomposeBeziers', 'WindScan → SpansOf → ExpandSpans']);
    const b = plan.passes[1];
    // ExpandSpans feeds once per token, at the end: a loop, not a worklist.
    expect(b.wgsl).toContain('again = true;');
    expect(b.wgsl).not.toContain('var<private> F2');
    expect(b.bindings.map((x) => x.role)).toEqual(['meta', 'grid', 'grid', 'sink']);
  });

  it('lowers a parameterized map prefix (TransformBeziers → RasterizeParallel)', () => {
    const src = `${nlSrc}\nRasterizeMapped (M : Matrix) : Bezier >> CoverageSpan\n    ⇒ TransformBeziers (M) → RasterizeParallel\n`;
    const plan = compileLibrary([...sources, src]).lower('RasterizeMapped', frame, 'coverage');
    expect(plan.paramWidth).toBe(6);
    const a = plan.passes[0];
    expect(a.name).toBe('TransformBeziers → DecomposeBeziers');
    expect(a.bindings.map((x) => x.name)).toEqual(['META', 'INBUF', 'P', 'OVERFLOW', 'G0', 'G1']);
    expect(a.wgsl).toContain('P[0u]');
    expect(a.wgsl).toContain('st1('); // TransformBeziers emits into DecomposeBeziers
  });

  it('appends tokens for a pipeline of maps and feedback (ExpandSpans alone)', () => {
    const library = compileLibrary([...sources, 'Expand : CoverageSpan >> CoveragePoint\n    ⇒ ExpandSpans\n']);
    const plan = library.lower('Expand', [1], { appended: 4 });
    expect(plan.passes).toHaveLength(1);
    expect(plan.passes[0].bindings.map((x) => x.name)).toEqual(['META', 'INBUF', 'OUT', 'COUNT']);
    expect(plan.grids).toEqual([]);
  });

  it('refuses what no declaration licenses, naming the declaration', () => {
    const refuse = (nile: string, name: string, why: RegExp) => {
      const library = compileLibrary([...sources, nile]);
      expect(() => library.lower(name, frame, 'coverage')).toThrow(LowerError);
      expect(() => library.lower(name, frame, 'coverage')).toThrow(why);
    };
    refuse(nlSrc.replace('GroupBy (@y, @x)', 'GroupBy stable (@y, @x)'), 'RasterizeParallel', /stable cannot lower to atomic grids/);
    // The sequential rasterizer: SortBy has no parallel reading.
    refuse('', 'Rasterize', /SortBy needs the whole stream in order/);
    // Carried state on an ungrouped stream.
    refuse('Combine : EdgeSample >> CoverageSpan\n    ⇒ DecomposeBeziers → CombineEdgeSamples\n', 'Combine', /a flush body runs once per stream; it needs a segment/);
    // A scan by the wrong key.
    refuse(nlSrc.replace('+[ h ] by @y', '+[ h ] by @x'), 'RasterizeParallel', /scans by a field that is not the grid's major key/);
    // A window that does not declare its segment.
    refuse(nlSrc.replace('∀ p ∷ q by @y', '∀ p ∷ q'), 'RasterizeParallel', /must declare its segment/);
  });
});

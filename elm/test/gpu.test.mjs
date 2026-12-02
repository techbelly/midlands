// The GPU lowering: what a plan gives a host, and what is refused, in what
// words. (The WGSL itself, for every pipeline of every demo library, is held
// to the recording in tools/corpus.json by tools/corpus.test.ts.)
import { describe, expect, it } from 'vitest';
import { ask, hasElm } from '../umgeni.mjs';
import { gezira, library, mooi, roda } from './sources.mjs';

// gezira's rasterizer, and roda's said for the GPU: what the refusals below are made from.
const rasterizers = ['types.nl', 'bezier.nl', 'rasterize.nl', 'texture.nl'].map(gezira);
const parallel = roda('rasterize-parallel.nl');

describe.skipIf(!hasElm)('the GPU lowering', () => {
  // What a host needs beside the shaders, on a pipeline every page draws with.
  it('gives a plan the runtime can run: the rasterizer in two passes', () => {
    const sources = library('vector.nl-lib');
    const [{ plan }] = ask({ task: 'lower', sources, mooi, pipelines: [{ process: 'RasterizePixels', extent: [480, 640], sink: 'coverage' }] });
    expect(plan.passes.map((p) => p.over)).toEqual(['tokens', 'segments']);
    expect(plan).toMatchObject({ name: 'RasterizePixels', inputWidth: 6, paramWidth: 0, extent: [480, 640], cells: 480 * 640, metaBytes: 32, workgroupSize: 64 });
    expect(plan.grids.length).toBeGreaterThan(0);
    expect(plan.passes[0].bindings[0]).toEqual({ name: 'META', role: 'meta', access: 'uniform', type: 'Meta' });
  });

  // A pipeline with no kernel between its input and a grid, or between a
  // grid and the sink, still makes a pass there: the tokens straight through.
  it('makes a pass of no kernels where a pipeline only groups and sums', () => {
    const sources = [...rasterizers, `${parallel}\nSummed : EdgeSample >> EdgeSample\n    ⇒ GroupBy (@y, @x) → ReduceBy (@y, @x; a ⊕ +, h ⊕ +)\n`];
    const [{ plan }] = ask({ task: 'lower', sources, mooi, pipelines: [{ process: 'Summed', extent: [36, 88], sink: { appended: 4 } }] });
    expect(plan.passes.map((p) => [p.name, p.over])).toEqual([['(→)', 'tokens'], ['(→)', 'segments']]);
    expect(plan.passes[1].bindings.map((b) => b.name)).toEqual(['META', 'G0', 'G1', 'OUT', 'COUNT']);
  });

  // The TypeScript lowering refuses each of these in these words: the two
  // were run side by side on them, and on every plan of the corpus whole.
  it('refuses what the Nile does not say enough for, naming what is missing', () => {
    const refused = (nile, process, extent = [36, 88]) => ask({ task: 'lower', sources: [...rasterizers, nile], mooi, pipelines: [{ process, extent, sink: 'coverage' }] })[0].refused;
    expect(refused(parallel.replace('GroupBy (@y, @x)', 'GroupBy stable (@y, @x)'), 'RasterizeParallel'))
      .toBe("'RasterizeParallel': GroupBy stable cannot lower to atomic grids (order would matter)");
    expect(refused(parallel.replace('a ⊕ +, h ⊕ +', 'a ⊕ ×, h ⊕ +'), 'RasterizeParallel'))
      .toBe("'RasterizeParallel': ReduceBy combines a field with an operator that has no atomic (only '+' so far)");
    expect(refused(parallel.replace('a ⊕ +, h ⊕ +', 'a ⊕ +'), 'RasterizeParallel'))
      .toBe("'RasterizeParallel': a grid holds keys and reduced fields only; the token has other fields too");
    expect(refused(parallel, 'RasterizeParallel', [36]))
      .toBe("'RasterizeParallel': GroupBy has 2 keys, but the host gave 1 extents");
    expect(refused(parallel, 'RasterizeParallel', [4, 4, 4]))
      .toBe("'RasterizeParallel': grids have one or two keys, given 3 extents");
    expect(refused(`${parallel}\nGrouped : Bezier >> EdgeSample\n    ⇒ DecomposeBeziers → GroupBy (@y, @x)\n`, 'Grouped'))
      .toBe("'Grouped': GroupBy without a ReduceBy after it needs a sort, which has no parallel lowering");
    expect(refused(`${parallel}\nReduced : Bezier >> EdgeSample\n    ⇒ DecomposeBeziers → ReduceBy (@y, @x; a ⊕ +, h ⊕ +)\n`, 'Reduced'))
      .toBe("'Reduced': ReduceBy without a GroupBy before it");
    expect(refused(`${parallel}\nJustSorted : EdgeSample >> EdgeSample\n    ⇒ SortBy (@y)\n`, 'JustSorted'))
      .toBe("'JustSorted': cannot tell its input width");
    expect(refused(parallel, 'Rasterize'))
      .toBe("'Rasterize': SortBy needs the whole stream in order, which has no parallel lowering");
    // A cell of the grid is a group only if the reduction is by the keys grouped by.
    expect(refused(parallel.replace('ReduceBy (@y, @x;', 'ReduceBy (@y;'), 'RasterizeParallel'))
      .toBe("'RasterizeParallel': ReduceBy reduces by other keys than the GroupBy before it groups by");
    // A kernel that keeps state: only by a declared scan or window, by the grid's major key.
    expect(refused(parallel.replace('+[ h ] by @y', '+[ h ] by @x'), 'RasterizeParallel'))
      .toBe("'WindScan' in 'RasterizeParallel': scans by a field that is not the grid's major key");
    expect(refused(parallel.replace('∀ p ∷ q by @y', '∀ p ∷ q'), 'RasterizeParallel'))
      .toBe("'SpansOf' in 'RasterizeParallel': the window must declare its segment ('∷ … by @key') to run one segment per thread");
    expect(refused(parallel.replace('∀ p ∷ q by @y', '∀ p ∷ q by @x'), 'RasterizeParallel'))
      .toBe("'SpansOf' in 'RasterizeParallel': windows by a field that is not the grid's major key carried through the stages before it");
    const accum = "Accum : EdgeSample >> EdgeSample\n    s = 0\n    ∀ (x, y, a, h)\n        s' = s + h\n        >> (x, y, a, s')\n";
    expect(refused(`${parallel}\n${accum}\nUndeclared : Bezier >> EdgeSample\n    ⇒ EdgeSums (DecomposeBeziers) → Accum\n`, 'Undeclared'))
      .toBe("'Accum' in 'Undeclared': carries state across tokens without declaring a scan or window by the grid's major key");
    expect(refused(`${parallel}\n${accum}\nUngrouped : EdgeSample >> EdgeSample\n    ⇒ Accum\n`, 'Ungrouped'))
      .toBe("'Accum' in 'Ungrouped': carries state across tokens; it needs a declared scan or window over a grouped stream (GroupBy → ReduceBy before it)");
    expect(refused(`${parallel}\nCombine : EdgeSample >> CoverageSpan\n    ⇒ DecomposeBeziers → CombineEdgeSamples\n`, 'Combine'))
      .toBe("'CombineEdgeSamples' in 'Combine': a flush body runs once per stream; it needs a segment (GroupBy → ReduceBy before it)");
  });

  it('refuses what is not a fused pipeline, and says what is not a texture', () => {
    const sources = library('vector.nl-lib');
    const [said] = ask({ task: 'lower', sources, mooi, pipelines: [{ process: 'Nowhere', extent: [8, 8], sink: 'coverage' }] });
    expect(said.refused).toMatch(/'Nowhere' is not a fused pipeline/);
    expect(ask({ task: 'textures', sources, mooi, processes: ['Nowhere'] })).toEqual([{ ok: false, reason: "'Nowhere' did not compile" }]);
    // A texture is called with a point and nothing else, so a process that wants parameters is not one by itself.
    expect(ask({ task: 'textures', sources, mooi, processes: ['UniformColor'] })).toEqual([
      { ok: false, reason: "'UniformColor' takes parameters, and a texture is given none: name a pipeline that gives it them" },
    ]);
  });
});

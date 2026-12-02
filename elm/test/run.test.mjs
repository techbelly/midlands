// The IR run in Elm against the code the TypeScript back end makes of it:
// the same curves through the same rasterizers, the same spans. The three
// rasterizers between them use every kind of stage but Reverse and the Dups.
import { describe, expect, it } from 'vitest';
import { compileLibraryFile, librarySourceTexts, read } from '../../demos/src/sources.ts';
import { ask, hasElm } from '../umgeni.mjs';

const LIBRARY = 'demos/nl/derivative.nl-lib';
const mooi = Object.fromEntries(['values', 'nile', 'sugar', 'pipelines'].map((name) => [name, read(`umgeni/src/semantics/${name}.mooi`)]));

// A curve closed by its chord, as two Béziers.
const closed = ([ax, ay, bx, by, cx, cy]) => [[ax, ay, bx, by, cx, cy], [cx, cy, (ax + cx) / 2, (ay + cy) / 2, ax, ay]];
const SHAPES = {
  'a bulge': closed([2.5, 9.25, 7, -1.5, 12.75, 8.5]),
  'a curve that turns back': closed([3.2, 3.1, 14.6, 6.4, 4.9, 11.3]),
  'nothing': [],
};

describe.skipIf(!hasElm)('the IR run in Elm', () => {
  const ts = compileLibraryFile(LIBRARY).api;
  const sources = librarySourceTexts(LIBRARY);
  for (const process of ['Rasterize', 'RasterizeParallel', 'RasterizeExact']) {
    for (const [name, input] of Object.entries(SHAPES)) {
      it(`gives ${process} of ${name} the spans the TypeScript back end does`, async () => {
        const elm = await ask({ task: 'run', sources, mooi, process, params: [], input });
        const expected = ts[process]().run(input.map((t) => [...t]));
        if (input.length > 0) expect(expected.length).toBeGreaterThan(3);
        expect(elm).toEqual(expected.map((t) => [...t]));
      });
    }
  }

  it('says so when asked for a process there is not', async () => {
    await expect(ask({ task: 'run', sources, mooi, process: 'Nowhere', params: [], input: [] })).rejects.toThrow(/no process 'Nowhere'/);
  });
});

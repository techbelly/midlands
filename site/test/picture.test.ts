// The picture page, short of the browser. The page's Elm reads the SVG
// file, writes Nile for its gradients and plans each shape's paintings
// (PictureCheck.elm gives that plan here); the Nile the page names is
// compiled with what it wrote; and every painting is run, as host.js runs
// it, down to pixels. What is left untested is the browser's part: the
// canvases, and the look of it.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { beforeAll, describe, expect, it } from 'vitest';
import { parseTrueType } from '../../notebook/src/text/ttf.js';
import { compileLibrary, type CompiledLibrary } from '../../runtime/compile.js';
import { hasElm } from '../../umgeni/umgeni.mjs';
// @ts-expect-error: a plain script, shared with the page's host
import { flow } from '../flow.js';

const root = new URL('../../', import.meta.url);
const read = (path: string) => readFileSync(new URL(path, root), 'utf8');

type Stage = { process: string; params: unknown };
type Paint = { parts: number[][][]; each: Stage[]; then: Stage[] };
type Plan = { textures: string; width: number; height: number; layers: { name: string; paints: Paint[] }[] };

// The page's Elm, asked for its plan. A compiled Elm program hangs itself
// on `this` and answers through a port.
function planFor(svg: string): Promise<Plan> {
  const built = fileURLToPath(new URL('umgeni/build/picture-check.js', root));
  execFileSync('elm', ['make', '../site/test/PictureCheck.elm', `--output=${built}`], { cwd: fileURLToPath(new URL('umgeni/', root)), stdio: 'pipe' });
  const scope: { Elm?: any } = {};
  new Function(readFileSync(built, 'utf8')).call(scope);
  const font = parseTrueType(readFileSync(new URL('notebook/fonts/SourceSerif4.ttf', root)));
  const fonts = [...svg.matchAll(/<text\b[^>]*>([^<]*)</g)].map(([, written]) => {
    const text = written.trim();
    return { text, ascent: font.ascent, glyphs: [...text].map((letter) => { const { advance, beziers } = font.glyphFor(letter); return { advance, beziers }; }) };
  });
  return new Promise((resolve, reject) => {
    const app = scope.Elm.PictureCheck.init({ flags: { svg, fonts } });
    app.ports.planned.subscribe((said: Plan & { error?: string }) => (said.error ? reject(new Error(said.error)) : resolve(said)));
  });
}

// The Nile the page compiles: what its data-nile lists, from where the
// site's build copies each file (site/build.mjs).
function pageSources(): string[] {
  const listed = /data-nile="([^"]*)"/.exec(read('site/pages/picture.html'))![1].split(/\s+/);
  return listed.map((path) => read(path === 'nile/svg.nl' ? 'notebook/nl/svg.nl' : path.startsWith('nile/') ? `site/${path}` : path));
}

describe.skipIf(!hasElm)('the picture page', () => {
  let plan: Plan;
  let library: CompiledLibrary;
  beforeAll(async () => {
    plan = await planFor(read('site/picture.svg'));
    library = compileLibrary([...pageSources(), plan.textures]);
  }, 120_000);

  it('reads the picture, and compiles gezira with the textures it wrote', () => {
    expect(plan.layers.length).toBeGreaterThan(10);
    expect(new Set(plan.layers.map((layer) => layer.name)).size).toBe(plan.layers.length); // each shape has its own name
    expect(plan.textures).toContain('LinearGradient');
    expect(plan.textures).toContain('RadialGradient');
    expect(library.unsupported).toEqual([]);
  });

  it('paints every shape, inside the picture', () => {
    const painted = plan.layers.map((layer) => {
      const pixels = layer.paints.flatMap((paint) => flow(library.api, paint).tokens as number[][]);
      for (const [alpha, , , , x, y, coverage] of pixels) {
        if (!(x >= 0 && x < plan.width && y >= 0 && y < plan.height)) throw new Error(`${layer.name}: a pixel at ${x}, ${y}`);
        // (a gradient that fades to nothing ends a rounding error either side of 0)
        if (!(alpha > -1e-9 && alpha < 1 + 1e-9 && coverage > 0 && coverage <= 1)) throw new Error(`${layer.name}: alpha ${alpha}, coverage ${coverage}`);
      }
      return `${layer.name}: ${layer.paints.length} painting${layer.paints.length === 1 ? '' : 's'}, ${pixels.length} pixels`;
    });
    expect(painted).toMatchSnapshot();
  });

  it('says how many tokens there are between the stages', () => {
    const river = plan.layers.find((layer) => layer.name === 'the river')!.paints[0];
    const { counts } = flow(library.api, river);
    expect(counts.length).toBe(1 + river.each.length + river.then.length);
    expect(counts.every((count: number) => count > 0)).toBe(true);
    // A stream cut short is the same stream, so far.
    expect(flow(library.api, river, 3).counts).toEqual(counts.slice(0, 4));
  });
});

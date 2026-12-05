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
import { flow, mixed as mixedBy, mixing, takeFrontFirst } from '../flow.js';

const root = new URL('../../', import.meta.url);
const read = (path: string) => readFileSync(new URL(path, root), 'utf8');

type Stage = { process: string; params: unknown };
type Paint = { parts: number[][][]; each: Stage[]; then: Stage[] };
type Plan = { textures: string; width: number; height: number; layers: { name: string; asked: { paints: Paint[]; mix: Stage[]; into: { key: string; round: number; last: boolean } } }[] };

// The page's Elm, asked for its plan. A compiled Elm program hangs itself
// on `this` and answers through a port.
function planner(): (svg: string) => Promise<Plan> {
  const built = fileURLToPath(new URL('umgeni/build/picture-check.js', root));
  execFileSync('elm', ['make', '../site/test/PictureCheck.elm', `--output=${built}`], { cwd: fileURLToPath(new URL('umgeni/', root)), stdio: 'pipe' });
  const scope: { Elm?: any } = {};
  new Function(readFileSync(built, 'utf8')).call(scope);
  const font = parseTrueType(readFileSync(new URL('site/fonts/picture-serif.ttf', root)));
  return (svg) => {
    const fonts = [...svg.matchAll(/<text\b[^>]*>([^<]*)</g)].map(([, written]) => {
      const text = written.trim();
      return { text, ascent: font.ascent, glyphs: [...text].map((letter) => { const { advance, beziers } = font.glyphFor(letter); return { advance, beziers }; }) };
    });
    return new Promise((resolve, reject) => {
      const app = scope.Elm.PictureCheck.init({ flags: { svg, fonts } });
      app.ports.planned.subscribe((said: Plan & { error?: string }) => (said.error ? reject(new Error(said.error)) : resolve(said)));
    });
  };
}

// The Nile the page compiles: what its data-nile lists, from where the
// site's build copies each file (site/build.mjs).
function pageSources(): string[] {
  const listed = /data-nile="([^"]*)"/.exec(read('site/pages/picture.html'))![1].split(/\s+/);
  return listed.map((path) => read(path === 'nile/svg.nl' ? 'notebook/nl/svg.nl' : path.startsWith('nile/') ? `site/${path}` : path));
}

describe.skipIf(!hasElm)('the picture page', () => {
  let planFor: (svg: string) => Promise<Plan>;
  let plan: Plan;
  let library: CompiledLibrary;
  beforeAll(async () => {
    planFor = planner();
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

  // Every shape's painted pixels, painting by painting in their order:
  // worked out once, for the tests that want them.
  let painted: { tokens: number[][] }[][] | undefined;
  const flows = () => (painted ??= plan.layers.map((layer) => layer.asked.paints.map((paint) => ({ tokens: flow(library.api, paint).tokens as number[][] }))));
  const pieces = () => flows().map((ofLayer) => ofLayer.flatMap((one) => one.tokens));

  it('paints every shape, inside the picture', () => {
    const painted = plan.layers.map((layer, at) => {
      const pixels = pieces()[at];
      for (const [alpha, , , , x, y, coverage] of pixels) {
        if (!(x >= 0 && x < plan.width && y >= 0 && y < plan.height)) throw new Error(`${layer.name}: a pixel at ${x}, ${y}`);
        // (a gradient that fades to nothing ends a rounding error either side of 0)
        if (!(alpha > -1e-9 && alpha < 1 + 1e-9 && coverage > 0 && coverage <= 1)) throw new Error(`${layer.name}: alpha ${alpha}, coverage ${coverage}`);
      }
      return `${layer.name}: ${layer.asked.paints.length} painting${layer.asked.paints.length === 1 ? '' : 's'}, ${pixels.length} pixels`;
    });
    expect(painted).toMatchSnapshot();
  });

  // The mixing the page asks for (roda/over.nl, run as host.js runs it)
  // against the mixing written out: every piece laid over what its pixel
  // holds, in the order the pieces come.
  const loop = (painted: number[][]): Map<string, number[]> => {
    const held = new Map<string, number[]>();
    for (const [a, r, g, b, x, y, c] of painted) {
      const under = held.get(`${x},${y}`) ?? [0, 0, 0, 0];
      const keep = 1 - a * c;
      held.set(`${x},${y}`, [a * c + under[0] * keep, r * c + under[1] * keep, g * c + under[2] * keep, b * c + under[3] * keep]);
    }
    return held;
  };
  // The page's mixing adds the pieces up front first, where the loop lays
  // them down back first: the same numbers but for the last place or two.
  const same = (pixels: number[][], held: Map<string, number[]>, what: string) => {
    expect(pixels.length, what).toBe(held.size);
    for (const [x, y, ...colour] of pixels) {
      const want = held.get(`${x},${y}`)!;
      colour.forEach((value, i) => { if (!(Math.abs(value - want[i]) < 1e-12)) throw new Error(`${what}: at ${x}, ${y} the loop has ${want} and Nile ${colour}`); });
    }
  };

  it('asks for every shape\'s pixels to be mixed, by Nile processes the page compiles', () => {
    for (const layer of plan.layers) {
      expect(layer.asked.mix.map((stage) => stage.process)).toEqual(['MixPainted']);
      for (const stage of layer.asked.mix) expect(library.api[stage.process]).toBeTypeOf('function');
    }
  });

  it('mixes each shape\'s pixels in Nile as a loop would', () => {
    plan.layers.forEach((layer, at) => same(mixedBy(library.api, flows()[at], layer.asked.mix), loop(pieces()[at]), layer.name));
  });

  it('mixes the whole picture in Nile as a loop would, given a shape at a time from the front', () => {
    // As host.js does it: the layers front first, each one's pixels taken and let go.
    expect(plan.layers.map((layer) => layer.asked.into.last)).toEqual(plan.layers.map((_, at) => at === 0));
    const picture = mixing(library.api, plan.layers[0].asked.mix);
    for (let at = plan.layers.length - 1; at >= 0; at--) takeFrontFirst(picture, flows()[at]);
    const pixels: number[][] = picture.end();
    same(pixels, loop(pieces().flat()), 'the whole picture');
    // The sky is painted first and covers the picture, so every pixel is said, once.
    expect(pixels.length).toBe(plan.width * plan.height);
    expect(pixels.every(([, , alpha]) => Math.abs(alpha - 1) < 1e-9)).toBe(true);
  });

  it('says what it will not draw, and why', async () => {
    const svg = (inside: string) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">${inside}</svg>`;
    await expect(planFor(svg('<path d="M0 0 L9 9 Z 3 4"/>'))).rejects.toThrow('numbers follow a Z');
    await expect(planFor(svg('<path fill="none" stroke="#000000" d="M0 0 L9 9 m5 5 L20 20"><title>two lines</title></path>'))).rejects.toThrow('two lines: a path with a line along it must start each of its stretches with M');
    await expect(planFor(svg('<path fill="url(#nowhere)" d="M0 0 L9 9 L0 9 Z"><title>a corner</title></path>'))).rejects.toThrow("a corner is painted with a gradient the file does not have, 'nowhere'");
    await expect(planFor(svg('<defs><linearGradient id="bare" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="9" y2="0"/></defs>'))).rejects.toThrow("the gradient 'bare' has no stops");
    await expect(planFor(svg('<circle cx="5" cy="5" r="50%"/>'))).rejects.toThrow('this page reads plain numbers, not r="50%"');
    await expect(planFor(svg('<circle cx="5" cy="5" r="5" fill="red"/>'))).rejects.toThrow('colours written #rrggbb, not red');
    await expect(planFor(svg('<g><circle cx="5" cy="5" r="5"/></g>'))).rejects.toThrow('this page does not draw a <g>');
  });

  it('writes a gradient so that its colours hold before its first stop and after its last', async () => {
    const stops = (inside: string) => planFor(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="100" y2="0">${inside}</linearGradient></defs></svg>`);
    const spans = async (inside: string) => [...(await stops(inside)).textures.matchAll(/ColorSpan \((\([^)]*\)), (\([^)]*\)), ([0-9.]+)\)/g)].map(([, from, to, length]) => `${from} to ${to} over ${length}`);
    const red = '<stop offset="0.25" stop-color="#ff0000"/>', blue = '<stop offset="0.75" stop-color="#0000ff"/>';
    expect(await spans(red + blue)).toEqual(['(1, 1, 0, 0) to (1, 1, 0, 0) over 0.25', '(1, 1, 0, 0) to (1, 0, 0, 1) over 0.5', '(1, 0, 0, 1) to (1, 0, 0, 1) over 0.25']);
    expect(await spans(red)).toEqual(['(1, 1, 0, 0) to (1, 1, 0, 0) over 0.25', '(1, 1, 0, 0) to (1, 1, 0, 0) over 0.75']);
    expect(await spans('<stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/>')).toEqual(['(1, 1, 0, 0) to (1, 0, 0, 1) over 1']);
    // And a texture written so compiles, and pads as the file says it should.
    const padded = await stops(red + blue);
    const nile = compileLibrary([...pageSources(), padded.textures]).api;
    const colourAt = (x: number) => nile.GPaint({ V: [1, 0, 0, 1, 0, 0] }).run([[x, 5]])[0];
    expect(colourAt(10)).toEqual([1, 1, 0, 0]);
    expect(colourAt(90)).toEqual([1, 0, 0, 1]);
    expect(colourAt(50)).toEqual([1, 0.5, 0, 0.5]);
  });

  it('says how many tokens there are between the stages', () => {
    const river = plan.layers.find((layer) => layer.name === 'the river')!.asked.paints[0];
    const { counts } = flow(library.api, river);
    expect(counts.length).toBe(1 + river.each.length + river.then.length);
    expect(counts.every((count: number) => count > 0)).toBe(true);
    // A stream cut short is the same stream, so far.
    expect(flow(library.api, river, 3).counts).toEqual(counts.slice(0, 4));
  });
});

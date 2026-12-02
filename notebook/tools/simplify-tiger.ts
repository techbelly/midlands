// Writes notebook/tiger-simplified.svg: the tiger with its filled paths made
// of fewer cubics, by the derivative of the rasterizer that draws them
// (src/simplify/simplify.ts). The tiger page offers it beside the tiger as
// drawn.
//
// Each path that is filled and not stroked (162 of the 240, with four
// fifths of the cubics) is simplified by itself, against its own picture at
// the size the page first shows it, 680 pixels across: an anchor is taken
// away only if, the points about it refitted, no pixel of that path's
// coverage differs by more than --worst, counting a pixel for as much of it
// as shows through the paths painted afterwards (--all counts every pixel
// whole). A path that shows nowhere is left out. The stroked paths are left
// as they are. The paths are shared out among --jobs processes of this same tool.
//
// With --keep 0.5 each filled path is brought down to half its cubics (or
// as near as it will go), the anchors that cost the picture least going
// first, whatever pixels differ by then.
//
// Run: npx tsx notebook/tools/simplify-tiger.ts [--worst 0.04] [--keep 1] [--size 680] [--jobs 8] [--all] [--out file]

import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { compileLibraryFile, read, ROOT } from '../src/sources.js';
import { ringOf, simplify, type Ring } from '../src/simplify/simplify.js';
import { blankImage } from '../src/vector/spans.js';
import { parseSvg, type Svg } from '../src/vector/svg.js';
import { fitView, paintPaths, tigerPaths } from '../src/vector/tiger.js';
import { ringsFitted, showing, withRings } from '../src/simplify/svg.js';

const flag = (name: string, otherwise: string): string => {
  const at = process.argv.indexOf(`--${name}`);
  return at < 0 ? otherwise : process.argv[at + 1];
};
const worst = Number(flag('worst', '0.04')), size = Number(flag('size', '680')), jobs = Number(flag('jobs', '8'));
const out = flag('out', 'notebook/tiger-simplified.svg');
const keep = Number(flag('keep', '1')); // the share of each filled path's cubics to come down to, whatever the picture
const all = process.argv.includes('--all'); // hold every path's whole picture, shown or not
const part = flag('part', ''); // "3/8 file.json": one share of the paths, for the process that asks

const source = read('notebook/tiger.svg');
const plain = compileLibraryFile('notebook/nl/vector.nl-lib', { target: 'wasm' });
const tiger = parseSvg(source, plain.api);
const view = fitView(size, size);

interface Fitted { path: number; ring: Ring; tried: number; differs: number; worst: number }

if (part) {
  // One share: every filled, unstroked path whose number is mine.
  const [share, of] = part.split('/').map(Number);
  const DIRECTIONS = 32;
  const moving = compileLibraryFile('notebook/nl/vector.nl-lib', { directions: DIRECTIONS, target: 'wasm' });
  const tools = { plain: plain.api, moving: moving.api, directions: DIRECTIONS };
  const fitted: Fitted[] = [];
  const rings = ringsFitted(tiger, view);
  const shows = all ? null : showing(plain.api, tiger, view, size, rings);
  rings.forEach((ring, path) => {
    if (!ring || path % of !== share) return;
    const most = keep < 1 ? Math.max(2, Math.ceil((ring.length / 3) * keep)) : undefined;
    const made = simplify(tools, ring, { worst, shows: shows?.[path] ?? undefined, most });
    fitted.push({ path, ring: made.ring, tried: made.tried, differs: made.differs, worst: made.worst });
  });
  writeFileSync(flag('json', ''), JSON.stringify(fitted));
} else {
  const t0 = performance.now();
  const dir = mkdtempSync(join(tmpdir(), 'simplify-tiger-'));
  const me = fileURLToPath(import.meta.url);
  const shares = await Promise.all(Array.from({ length: jobs }, (_, i) => new Promise<Fitted[]>((done, failed) => {
    const json = join(dir, `${i}.json`);
    const child = spawn('npx', ['tsx', me, '--worst', String(worst), '--size', String(size), '--keep', String(keep), '--part', `${i}/${jobs}`, '--json', json, ...(all ? ['--all'] : [])], { stdio: 'inherit' });
    child.on('error', failed);
    child.on('exit', (code) => (code === 0 ? done(JSON.parse(readFileSync(json, 'utf8')) as Fitted[]) : failed(new Error(`share ${i} ended with ${code}`))));
  })));
  rmSync(dir, { recursive: true });
  const fitted = shares.flat().sort((a, b) => a.path - b.path);

  // Only the paths that came out of fewer cubics are written again.
  const rings = new Map(fitted.filter((f) => f.ring.length / 3 < tiger.paths[f.path].cubics.length).map((f) => [f.path, f.ring]));
  const gone = fitted.filter((f) => f.ring.length === 0).length;
  const svg = withRings(source, tiger, view, rings);
  writeFileSync(new URL(out, ROOT), svg);

  // What was made, read back as the page will read it.
  const simpler = parseSvg(svg, plain.api);
  const cubics = (s: Svg) => s.paths.reduce((n, p) => n + p.cubics.length, 0);
  const picture = (s: Svg, px: number) => {
    const img = blankImage(px, px);
    paintPaths(img, plain.api, tigerPaths(s, fitView(px, px), plain.api, px, px), 'RasterizeExact');
    return img.data;
  };
  const fewer = fitted.filter((f) => f.ring.length / 3 < tiger.paths[f.path].cubics.length);
  console.log(`${fitted.length} filled paths tried, ${fewer.length} made of fewer cubics, ${gone} of those showing nowhere and left out; ${tiger.paths.length} paths of ${cubics(tiger)} cubics became ${simpler.paths.length} of ${cubics(simpler)}`);
  console.log(`no pixel of any one path's coverage${all ? '' : ', as far as it shows,'} differs by more than ${Math.max(...fitted.map((f) => f.worst)).toFixed(3)} at ${size} px (asked: ${worst}${keep < 1 ? `, or ${keep} of each path's cubics` : ''})`);
  for (const px of [size, 2 * size]) {
    const a = picture(tiger, px), b = picture(simpler, px);
    let most = 0, changed = 0, sum = 0;
    for (let i = 0; i < a.length; i += 4) {
      const d = Math.max(Math.abs(a[i] - b[i]), Math.abs(a[i + 1] - b[i + 1]), Math.abs(a[i + 2] - b[i + 2]));
      if (d > 0) changed++;
      if (d > most) most = d;
      sum += d;
    }
    console.log(`the whole tiger at ${px} px: ${changed} of ${px * px} pixels differ, by at most ${most} of 255 and ${(sum / (px * px)).toFixed(4)} on average`);
  }
  console.log(`${out} written (${svg.length} bytes; the tiger as drawn is ${source.length}) in ${((performance.now() - t0) / 1000).toFixed(0)} s`);
}

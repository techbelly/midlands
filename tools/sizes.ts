// The sizes the READMEs quote, counted the same way every time: lines of
// source, blank lines and comments included (a comment is part of what a
// reader reads). Run: npm run sizes [-- --files]
//
// Tests, tools, generated files and the notebook's TypeScript are not
// counted. Elm is counted as elm-format lays it out, which is long: a
// `case` with four branches is a dozen lines.

import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
const lines = (f: string) => readFileSync(join(root, f), 'utf8').split('\n').filter((_, i, a) => i < a.length - 1 || a[i] !== '').length;
const files = (dir: string, ext: RegExp): string[] =>
  readdirSync(join(root, dir)).flatMap((n) => {
    const f = join(dir, n);
    return statSync(join(root, f)).isDirectory() ? files(f, ext) : ext.test(n) ? [f] : [];
  });
const elm = (...paths: string[]) => paths.flatMap((p) => (p.endsWith('.elm') ? [p] : files(p, /\.elm$/)));

const parts: [string, string[]][] = [
  ['gezira (Nile, unmodified)', files('gezira', /\.nl$/)],
  ['roda (Nile)', files('roda', /\.nl$/)],
  ["the notebook's own Nile", files('notebook/nl', /\.nl$/)],
  ['what Nile means (mooi)', files('umgeni/meaning', /\.mooi$/)],
  ['mooi (Elm)', elm('mooi/src')],
  ['umgeni: Nile to a syntax tree', elm('umgeni/src/Nile')],
  ['umgeni: syntax tree to IR', elm('umgeni/src/Umgeni/Elaborate.elm', 'umgeni/src/Umgeni/Elaborate', 'umgeni/src/Umgeni/Meaning.elm', 'umgeni/src/Umgeni/Staged.elm', 'umgeni/src/Umgeni/Substitute.elm', 'umgeni/src/Umgeni/Substitute', 'umgeni/src/Umgeni/Shape.elm', 'umgeni/src/Umgeni/Results.elm', 'umgeni/src/Umgeni/Ir.elm', 'umgeni/src/Umgeni/Ir')],
  ['umgeni: the interpreter, on numbers and on duals', elm('umgeni/src/Umgeni/Concrete.elm', 'umgeni/src/Umgeni/Dual.elm', 'umgeni/src/Umgeni/Dual/Numbers.elm', 'umgeni/src/Umgeni/Run.elm')],
  ['umgeni: the passes', elm('umgeni/src/Umgeni/Pass')],
  ['umgeni: IR to JavaScript', elm('umgeni/src/Umgeni/Js.elm', 'umgeni/src/Umgeni/ByKey.elm', 'umgeni/src/Umgeni/CLike.elm', 'umgeni/src/Umgeni/CLike', 'umgeni/src/Umgeni/Scalar.elm', 'umgeni/src/Umgeni/Lists.elm')],
  ['umgeni: IR to WebAssembly', elm('umgeni/src/Umgeni/Wasm.elm', 'umgeni/src/Umgeni/Wasm')],
  ['umgeni: IR to WGSL', elm('umgeni/src/Umgeni/Gpu')],
  ['umgeni: end to end, and the door', elm('umgeni/src/Umgeni/Compile.elm', 'umgeni/src/Main.elm')],
  ['runtime (TypeScript)', files('runtime', /\.ts$/)],
  ["the site's figures (Elm)", elm('site/src')],
];

const total = (fs: string[]) => fs.reduce((n, f) => n + lines(f), 0);
const counted = new Set(parts.flatMap(([, fs]) => fs));
const missed = elm('umgeni/src').filter((f) => !counted.has(f));
if (missed.length > 0) throw new Error(`not counted anywhere: ${missed.join(', ')}`);

const listed = process.argv.includes('--files');
for (const [name, fs] of parts) {
  console.log(String(total(fs)).padStart(7), name);
  if (listed) for (const f of fs) console.log(String(lines(f)).padStart(14), f);
}
const umgeni = parts.filter(([name]) => name.startsWith('umgeni')).flatMap(([, fs]) => fs);
console.log(String(total(umgeni)).padStart(7), 'umgeni, all of it');

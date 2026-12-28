import { build } from 'esbuild';
import { readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { renderPage } from './shell.mjs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { compiledSource } from '../../umgeni/umgeni.mjs';

const demos = new URL('../', import.meta.url).pathname;
const dist = join(demos, 'dist');

const embedSources = {
  name: 'embed-sources',
  setup(b) {
    b.onResolve({ filter: /(^|\/)source\.js$/ }, (args) => ({
      path: join(args.resolveDir, dirname(args.path), 'source.browser.ts'),
    }));
  },
};
const loader = { '.svg': 'text', '.nl': 'text', '.mooi': 'text', '.ttf': 'binary' };

const askElm = fileURLToPath(new URL('../../umgeni/umgeni.mjs', import.meta.url));
const elmFromNode = {
  name: 'elm-from-node',
  setup(b) {
    b.onResolve({ filter: /umgeni\/umgeni\.mjs$/ }, () => ({ path: askElm, external: true }));
  },
};
const elmInThePage = {
  name: 'elm-in-the-page',
  setup(b) {
    b.onLoad({ filter: /umgeni\/umgeni\.mjs$/ }, () => ({
      contents: [
        'const scope = {};',
        `(function () { ${compiledSource()} }).call(scope);`,
        'export function ask(request) {',
        '  const said = scope.respond(request);',
        "  if ('error' in said) throw new Error(said.error);",
        '  return said.ok;',
        '}',
      ].join('\n'),
      loader: 'js',
    }));
  },
};

const tmp = join(demos, 'tools/.nile-plugin.mjs');
await build({
  entryPoints: [join(demos, 'tools/nile-plugin.ts')],
  bundle: true,
  platform: 'node',
  format: 'esm',
  packages: 'external',
  outfile: tmp,
  plugins: [embedSources, elmFromNode],
  loader,
});
let nile;
try {
  nile = (await import(tmp)).nilePlugin(new URL('../../', import.meta.url));
} finally {
  rmSync(tmp);
}

rmSync(dist, { recursive: true, force: true });
const page = async (entry, outfile) =>
  build({
    entryPoints: [join(demos, entry)],
    bundle: true,
    format: 'iife',
    minify: true,
    plugins: [embedSources, elmInThePage, nile],
    loader,
    outfile: join(dist, outfile),
  });
await page('main.ts', 'app.js');
await page('tiger-main.ts', 'tiger-app.js');
await page('strokes-main.ts', 'strokes-app.js');
await page('paint-main.ts', 'paint-app.js');
await page('samples-main.ts', 'samples-app.js');
await page('derivative-main.ts', 'derivative-app.js');
await page('hinting-main.ts', 'hinting-app.js');
for (const f of readdirSync(join(demos, 'pages'))) writeFileSync(join(dist, f), renderPage(f, readFileSync(join(demos, 'pages', f), 'utf8')));
console.log('notebook/dist written — open index.html (text), tiger.html, strokes.html, paint.html, samples.html, derivative.html, hinting.html');

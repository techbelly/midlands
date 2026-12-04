// Builds the site into site/dist:
//
//   node site/build.mjs            (then serve site/dist with any static server)
//
// A page is prose in plain HTML (site/pages) with its figures in Elm
// (site/src/Page). This compiles every figure into one file, bundles the
// JavaScript that starts them, puts the line across the top and the foot on
// every page, and copies beside them the sources the figures read: gezira's
// and roda's Nile, and the equations that say what Nile means.
import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import { cpSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const at = (path) => fileURLToPath(new URL(path, root));
const dist = at('site/dist/');

const PAGES = [
  ['coverage.html', 'coverage'],
  ['streams.html', 'streams'],
  ['meaning.html', 'meaning'],
  ['machines.html', 'machines'],
  ['derivative.html', 'derivative'],
  ['picture.html', 'picture'],
];

const top = (file) => `<nav class="site">
  <a class="home" href="index.html">midlands</a>
  ${PAGES.map(([href, name]) => `<a href="${href}"${href === file ? ' aria-current="page"' : ''}>${name}</a>`).join('\n  ')}
  <a href="notebook/index.html">notebook</a>
  <a href="https://github.com/techbelly/midlands">source</a>
</nav>`;

const foot = `<footer class="site-foot">
  midlands is by Ben Griffiths, MIT licensed. Nile and gezira are Dan Amelang's, from the
  <a href="https://tinlizzie.org/VPRIPapers/">STEPS</a> project at Viewpoints Research Institute.
</footer>`;

rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });

// The figures: every Elm program under site/src/Page, in one file. (They
// are part of the compiler's Elm project, umgeni/elm.json, which they call.)
const figures = readdirSync(at('site/src/Page')).filter((f) => f.endsWith('.elm')).map((f) => at(`site/src/Page/${f}`));
execFileSync('elm', ['make', ...figures, '--optimize', `--output=${dist}figures.js`], { cwd: at('umgeni'), stdio: 'inherit' });

// The pages, each with the top and the foot.
for (const file of readdirSync(at('site/pages')).filter((f) => f.endsWith('.html'))) {
  const page = readFileSync(at(`site/pages/${file}`), 'utf8');
  writeFileSync(`${dist}${file}`, page.replace('<!-- top -->', top(file)).replace('<!-- foot -->', foot));
}
for (const file of ['style.css', 'tiger.png']) cpSync(at(`site/${file}`), `${dist}${file}`);
cpSync(at('site/fonts'), `${dist}fonts`, { recursive: true });

// What starts the figures, with what runs the code they generate (the
// runtime a compiled library runs on, for the CPU and for the GPU).
await build({ entryPoints: [at('site/start.js')], bundle: true, format: 'iife', minify: true, outfile: `${dist}start.js` });

// What the figures read, and a reader can too.
cpSync(at('gezira'), `${dist}gezira`, { recursive: true });
cpSync(at('roda'), `${dist}roda`, { recursive: true });
cpSync(at('umgeni/meaning'), `${dist}meaning`, { recursive: true, filter: (path) => !/\.ts$/.test(path) });
cpSync(at('mooi/examples'), `${dist}mooi`, { recursive: true });

// What the picture page draws and draws with: the picture, the page's own
// Nile beside the notebook's reading of SVG paths, and the font its
// letters' outlines are read from.
cpSync(at('site/picture.svg'), `${dist}picture.svg`);
cpSync(at('site/nile'), `${dist}nile`, { recursive: true });
cpSync(at('notebook/nl/svg.nl'), `${dist}nile/svg.nl`);
cpSync(at('notebook/fonts/SourceSerif4.ttf'), `${dist}fonts/SourceSerif4.ttf`);
cpSync(at('notebook/fonts/OFL.txt'), `${dist}fonts/SourceSerif4-OFL.txt`);

// The notebook: the older, longer pages (notebook/), built by their own script
// and put beside these.
execFileSync('node', [at('notebook/tools/build.mjs')], { stdio: 'inherit' });
cpSync(at('notebook/dist'), `${dist}notebook`, { recursive: true });
console.log(`site/dist: ${readdirSync(dist).join(' ')}`);

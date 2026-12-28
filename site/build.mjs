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

const figures = readdirSync(at('site/src/Page')).filter((f) => f.endsWith('.elm')).map((f) => at(`site/src/Page/${f}`));
execFileSync('elm', ['make', ...figures, '--optimize', `--output=${dist}figures.js`], { cwd: at('umgeni'), stdio: 'inherit' });

for (const file of readdirSync(at('site/pages')).filter((f) => f.endsWith('.html'))) {
  const page = readFileSync(at(`site/pages/${file}`), 'utf8');
  writeFileSync(`${dist}${file}`, page.replace('<!-- top -->', top(file)).replace('<!-- foot -->', foot));
}
for (const file of ['style.css', 'tiger.png']) cpSync(at(`site/${file}`), `${dist}${file}`);
cpSync(at('site/fonts'), `${dist}fonts`, { recursive: true });

await build({ entryPoints: [at('site/start.js')], bundle: true, format: 'iife', minify: true, outfile: `${dist}start.js` });

cpSync(at('gezira'), `${dist}gezira`, { recursive: true });
cpSync(at('roda'), `${dist}roda`, { recursive: true });
cpSync(at('umgeni/meaning'), `${dist}meaning`, { recursive: true, filter: (path) => !/\.ts$/.test(path) });
cpSync(at('mooi/examples'), `${dist}mooi`, { recursive: true });

cpSync(at('site/picture.svg'), `${dist}picture.svg`);
cpSync(at('site/nile'), `${dist}nile`, { recursive: true });
cpSync(at('notebook/nl/svg.nl'), `${dist}nile/svg.nl`);

execFileSync('node', [at('notebook/tools/build.mjs')], { stdio: 'inherit' });
cpSync(at('notebook/dist'), `${dist}notebook`, { recursive: true });
console.log(`site/dist: ${readdirSync(dist).join(' ')}`);

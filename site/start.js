// Each figure on a page is an Elm program (figures.js holds them all). Elm
// cannot read files, so this fetches what a figure asks for and starts it
// with them:
//
//   <div class="figure" data-figure="Coverage" data-nile="gezira/types.nl gezira/rasterize.nl"></div>
//
// data-nile lists Nile sources, in the order to compile them. Every figure
// is also given the equations that say what Nile means (meaning/*.mooi),
// and any other texts it names in data-texts, and is told how many of the
// screen's pixels wide it is. A figure that runs the code it generates asks
// host.js to (see there).
import { attach } from './host.js';

const text = async (path) => {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`${path}: ${response.status}`);
  return response.text();
};
const all = (paths) => Promise.all(paths.map(text));
const listed = (names) => (names ?? '').split(/\s+/).filter(Boolean);
const MEANING = ['syntax', 'values', 'nile', 'sugar', 'pipelines'];

for (const figure of document.querySelectorAll('[data-figure]')) {
  Promise.all([all(listed(figure.dataset.nile)), all(MEANING.map((name) => `meaning/${name}.mooi`)), all(listed(figure.dataset.texts))])
    .then(([nile, meaning, texts]) => {
      const mooi = Object.fromEntries(MEANING.map((name, i) => [name, meaning[i]]));
      attach(Elm.Page[figure.dataset.figure].init({ node: figure.appendChild(document.createElement('div')), flags: { nile, mooi, texts, pixels: figure.clientWidth * (window.devicePixelRatio || 1) } }));
    })
    .catch((why) => {
      figure.classList.add('figure-failed');
      figure.textContent = `This figure could not start: ${why.message}`;
    });
}

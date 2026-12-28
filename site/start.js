// Starts each [data-figure] with the texts it names in data-nile and data-texts, and with meaning/*.mooi.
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

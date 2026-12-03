// What the tests of the compiler read: the equations that say what Nile
// means, and Nile sources by name.
import { readdirSync, readFileSync } from 'node:fs';

const ROOT = new URL('../../', import.meta.url);
export const read = (path) => readFileSync(new URL(path, ROOT), 'utf8');

// The equations, as the compiler is handed them.
export const mooi = Object.fromEntries(['syntax', 'values', 'nile', 'sugar', 'pipelines'].map((name) => [name, read(`umgeni/meaning/${name}.mooi`)]));

export const gezira = (file) => read(`gezira/${file}`);
export const roda = (file) => read(`roda/${file}`);
// gezira whole. types.nl defines the operators the other files use, so it comes first.
export const geziraWhole = () => ['types.nl', ...readdirSync(new URL('gezira/', ROOT)).filter((f) => f.endsWith('.nl') && f !== 'types.nl').sort()].map(gezira);

// The libraries the demos compile: each a .nl-lib file naming its sources,
// one to a line, relative to itself (`--` starts a comment).
export const libraries = readdirSync(new URL('notebook/nl/', ROOT)).filter((f) => f.endsWith('.nl-lib'));
export const library = (name) =>
  read(`notebook/nl/${name}`)
    .split('\n')
    .map((line) => line.replace(/--.*/, '').trim())
    .filter(Boolean)
    .map((path) => readFileSync(new URL(path, new URL(`notebook/nl/${name}`, ROOT)), 'utf8'));

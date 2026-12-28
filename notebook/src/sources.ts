// Node-side: where the demos' Nile comes from, the .nl-lib files in notebook/nl.

import { readFileSync } from 'node:fs';
import { compileLibrary, type CompiledLibrary, type CompileOptions } from '../../runtime/compile.js';

export const ROOT = new URL('../../', import.meta.url);
export const read = (path: string, root: URL = ROOT) => readFileSync(new URL(path, root), 'utf8');

// The sources a .nl-lib file names, one per line, relative to itself: returned root-relative.
export function librarySources(manifest: string, root: URL = ROOT): string[] {
  const base = new URL(manifest, root);
  return read(manifest, root)
    .split('\n')
    .map((line) => line.replace(/--.*/, '').trim())
    .filter(Boolean)
    .map((p) => new URL(p, base).href.slice(root.href.length));
}

export const librarySourceTexts = (manifest: string, root: URL = ROOT): string[] =>
  librarySources(manifest, root).map((p) => read(p, root));

export function compileLibraryFile(manifest: string, opts: CompileOptions = {}, root: URL = ROOT): CompiledLibrary {
  return compileLibrary(librarySourceTexts(manifest, root), opts);
}

// The corpus: every demo library and gezira whole, as JavaScript, as
// JavaScript with WebAssembly inside, and as the WGSL of every pipeline and
// texture the GPU lowering takes (with the refusals it gives the rest).
// npm run corpus prints their hashes; tools/corpus.test.ts holds them to the
// ones recorded in tools/corpus.json.

import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { compileLibrary, type CompiledLibrary } from '../runtime/compile.js';
import { compileLibraryFile } from '../notebook/src/sources.js';

const ROOT = new URL('../', import.meta.url);
const at = (p: string) => new URL(p, ROOT);
const read = (p: string) => readFileSync(at(p), 'utf8');

export const RECORD = at('tools/corpus.json');
export const hashOf = (source: string) => createHash('sha256').update(source).digest('hex').slice(0, 16);
export const recorded = (): Record<string, string> => JSON.parse(readFileSync(RECORD, 'utf8')) as Record<string, string>;

// Each entry generates its source only when asked, so a caller can time or
// test one library at a time.
export function corpus(): [string, () => string][] {
  const libraries: [string, () => string][] = [];
  for (const f of readdirSync(at('notebook/nl/')).filter((f) => f.endsWith('.nl-lib')).sort()) {
    libraries.push([f, () => compileLibraryFile(`notebook/nl/${f}`).source]);
    libraries.push([`${f} (wasm)`, () => compileLibraryFile(`notebook/nl/${f}`, { target: 'wasm' }).source]);
    libraries.push([`${f} (wgsl)`, () => wgslOf(compileLibraryFile(`notebook/nl/${f}`))]);
  }
  // types.nl defines the operators the other files use, so it comes first.
  const gezira = ['types.nl', ...readdirSync(at('gezira/')).filter((f) => f.endsWith('.nl') && f !== 'types.nl').sort()];
  libraries.push(['gezira', () => compileLibrary(gezira.map((f) => read(`gezira/${f}`))).source]);
  return libraries;
}

// Every WGSL a library can give the GPU: each fused pipeline lowered to a
// coverage image and to appended tokens (or the reason it is refused), and
// each process as a texture (or why it is not one).
function wgslOf(lib: CompiledLibrary): string {
  const processes = lib.ir.processes;
  const fused = processes.filter((p) => p.k === 'fused');
  const lowered = lib.lowerEach(fused.flatMap((p) => [
    { process: p.name, extent: [64, 64], sink: 'coverage' as const },
    { process: p.name, extent: [8], sink: { appended: p.runs.length } },
  ]));
  const textures = lib.textures(processes.map((p) => p.name));
  const out: string[] = [];
  processes.forEach((p, i) => {
    if (p.k === 'fused') {
      const at = 2 * fused.indexOf(p);
      for (const [how, made] of [['coverage', lowered[at]], ['appended', lowered[at + 1]]] as const) {
        if ('refused' in made) out.push(`// ${p.name}, ${how}: refused, ${made.refused}\n`);
        else for (const pass of made.plan.passes) out.push(`// ${p.name}, ${how}: ${pass.name}\n${pass.wgsl}// bindings ${JSON.stringify(pass.bindings)}\n`);
      }
    }
    const t = textures[i];
    out.push(t.ok ? `// ${p.name} as a texture\n${t.wgsl}\n` : `// ${p.name} is not a texture: ${t.reason}\n`);
  });
  return out.join('\n');
}

// The optimization scoreboard: each variant's ops, bytes and time, its output held span-identical.

import { compileLibraryFile } from '../src/sources.js';
import { renderText } from '../src/text/host.js';
import type { CompileOptions } from '../../runtime/compile.js';
import { kernelOpCount } from '../../runtime/ir.js';
import { PARAGRAPH, median } from './bench-text.js';

const TEXT = PARAGRAPH;
const OPTS = { size: 18, width: 880, height: 360, margin: 8 };


interface Variant {
  name: string;
  opts: CompileOptions;
}
const VARIANTS: Variant[] = [
  { name: 'baseline', opts: { cse: false, boolCond: false, fuse: false, tail: false } },
  { name: '+cse', opts: { cse: true, boolCond: false, fuse: false } },
  { name: '+bool', opts: { cse: false, boolCond: true, fuse: false } },
  { name: '+cse +bool', opts: { cse: true, boolCond: true, fuse: false } },
  { name: '+fuse', opts: { cse: false, boolCond: false, fuse: true } },
  { name: 'all -tail', opts: { cse: true, boolCond: true, fuse: true, tail: false } },
  { name: 'all four', opts: { cse: true, boolCond: true, fuse: true } },
  { name: 'all + wasm', opts: { cse: true, boolCond: true, fuse: true, target: 'wasm' } },
];


let referenceSpans: string | null = null;

console.log(`paragraph: ${TEXT.length} chars @ ${OPTS.size}px, ${OPTS.width}x${OPTS.height}`);
console.log('variant     | dyn ops     | static ops | gen bytes | raster ms (median of 15)');
console.log('------------|-------------|------------|-----------|-------------------------');
for (const v of VARIANTS) {
  const wasm = v.opts.target === 'wasm';
  const counted = compileLibraryFile('notebook/nl/text.nl-lib', { ...v.opts, countOps: !wasm });
  const before = wasm ? 0 : counted.ops!();
  const { spans } = renderText(counted, TEXT, OPTS);
  const dynOps = wasm ? '—' : counted.ops!() - before;

  const sig = JSON.stringify(spans);
  if (referenceSpans === null) referenceSpans = sig;
  else if (sig !== referenceSpans) throw new Error(`variant '${v.name}' changed the output!`);

  const library = compileLibraryFile('notebook/nl/text.nl-lib', v.opts);
  const stat = library.ir.processes.reduce((n, p) => n + (p.k === 'kernel' ? kernelOpCount(p) : 0), 0);
  for (let i = 0; i < 5; i++) renderText(library, TEXT, OPTS);
  const times = Array.from({ length: 15 }, () => renderText(library, TEXT, OPTS).rasterMs);

  console.log(
    `${v.name.padEnd(11)} | ${String(dynOps).padStart(11)} | ${String(stat).padStart(10)} | ` +
    `${String(library.source.length).padStart(9)} | ${median(times).toFixed(2)}`,
  );
}
console.log('output-equality gate: all variants span-identical ✓');

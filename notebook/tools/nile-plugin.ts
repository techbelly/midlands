import type { Plugin } from 'esbuild';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { compileLibraryFile, librarySources, librarySourceTexts } from '../src/sources.js';

// esbuild plugin: a page imports a Nile library (a .nl-lib file) and gets it compiled.
export function nilePlugin(root: URL): Plugin {
  return {
    name: 'nile-library',
    setup(b) {
      b.onLoad({ filter: /\.nl-lib$/ }, (args) => {
        const manifest = pathToFileURL(args.path).href.slice(root.href.length);
        const t0 = performance.now();
        const library = compileLibraryFile(manifest, {}, root);
        const compileMs = performance.now() - t0;
        const wasm = compileLibraryFile(manifest, { target: 'wasm' }, root);
        if (library.unsupported.length > 0) {
          return { errors: [{ text: `${manifest}: unsupported processes: ${JSON.stringify(library.unsupported)}` }] };
        }
        const fused = library.ir.processes.filter((p) => p.k === 'fused');
        const lowered = library.lowerEach(fused.map((p) => ({ process: p.name, extent: [1, 1], sink: 'coverage' as const })));
        const plans = lowered.flatMap((made) => ('plan' in made ? [made.plan] : []));
        return {
          contents: [
            "import * as rt from './runtime/cpu/runtime.js';",
            `export const compileMs = ${compileMs.toFixed(1)};`,
            `export const sources = ${JSON.stringify(librarySourceTexts(manifest, root))};`,
            `export const nile = /* @__PURE__ */ rt.api(/* @__PURE__ */ (${library.source})(rt));`,
            `export const nileWasm = /* @__PURE__ */ rt.api(/* @__PURE__ */ (${wasm.source})(rt));`,
            ...plans.map((plan) => `export const ${plan.name}Plan = ${JSON.stringify(plan)};`),
          ].join('\n'),
          loader: 'js',
          resolveDir: fileURLToPath(root),
          watchFiles: librarySources(manifest, root).map((p) => fileURLToPath(new URL(p, root))),
        };
      });
    },
  };
}

// The Elm compiler, for Node: built on first use (if `elm` is installed),
// then asked things, and it answers before `ask` returns.
//
// In a browser the compiler is asked by port (src/Main.elm), and Elm
// answers a port a moment later, never at once. Node wants the answer now:
// tests and tools compile a library and go on to use it. So the compiled
// file is given one more line, which hands out Main's `respond`, the
// function from a request to its answer that the ports call too.
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = fileURLToPath(new URL('.', import.meta.url));

export const hasElm = spawnSync('elm', ['--version']).status === 0;

// Built once: a test run builds before its workers start (test/build.mjs)
// and says so here, so that no two of them write the file at once.
export function build() {
  if (process.env.UMGENI_BUILT) return;
  execFileSync('elm', ['make', 'src/Main.elm', '--optimize', '--output=build/umgeni.js'], { cwd: here, stdio: 'pipe' });
  process.env.UMGENI_BUILT = '1';
}

let respond = null;
function start() {
  build();
  const compiled = readFileSync(new URL('./build/umgeni.js', import.meta.url), 'utf8');
  const at = compiled.lastIndexOf('_Platform_export(');
  // Compiled Elm hangs itself on `this`: give it something to hang on.
  const scope = {};
  new Function(`${compiled.slice(0, at)}scope.respond = $author$project$Main$respond; ${compiled.slice(at)}`).call(scope);
  respond = scope.respond;
}

// The answer to a request (src/Main.elm lists them), or an error saying
// why there is none.
export function ask(request) {
  if (!respond) start();
  const said = respond(request);
  if ('error' in said) throw new Error(said.error);
  return said.ok;
}

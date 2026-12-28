// The Elm compiler, for Node: built on first use, and it answers before ask returns.
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = fileURLToPath(new URL('.', import.meta.url));

export const hasElm = spawnSync('elm', ['--version']).status === 0;

export function build() {
  if (process.env.UMGENI_BUILT) return;
  if (!hasElm) throw new Error('the compiler is written in Elm, and `elm` is not installed (Elm 0.19.1: npm install --global elm)');
  execFileSync('elm', ['make', 'src/Main.elm', '--optimize', '--output=build/umgeni.js'], { cwd: here, stdio: 'pipe' });
  process.env.UMGENI_BUILT = '1';
}

// The compiled compiler as text: run with `this` an object, it leaves `respond` there.
export function compiledSource() {
  build();
  const compiled = readFileSync(new URL('./build/umgeni.js', import.meta.url), 'utf8');
  const at = compiled.lastIndexOf('_Platform_export(');
  return `${compiled.slice(0, at)}scope.respond = $author$project$Main$respond; ${compiled.slice(at)}`;
}

let respond = null;
function start() {
  const scope = {};
  new Function(compiledSource()).call(scope);
  respond = scope.respond;
}

// The answer to a request; throws an Error saying why if there is none.
export function ask(request) {
  if (!respond) start();
  const said = respond(request);
  if ('error' in said) throw new Error(said.error);
  return said.ok;
}

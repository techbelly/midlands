// The Elm compiler, for Node: built on first use (if `elm` is installed),
// then asked things by port. Elm answers a port a moment later, never at
// once, so `ask` gives a promise; requests are answered one at a time, in
// the order asked.
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = fileURLToPath(new URL('.', import.meta.url));

export const hasElm = spawnSync('elm', ['--version']).status === 0;

let app = null;
let answered = null; // what the request now with Elm is waiting to be told
let last = Promise.resolve();
function start() {
  execFileSync('elm', ['make', 'src/Main.elm', '--optimize', '--output=build/umgeni.js'], { cwd: here, stdio: 'pipe' });
  // Compiled Elm hangs itself on `this`: give it something to hang on.
  const scope = {};
  new Function(readFileSync(new URL('./build/umgeni.js', import.meta.url), 'utf8')).call(scope);
  app = scope.Elm.Main.init();
  app.ports.answer.subscribe((v) => answered?.(v));
}

export function ask(request) {
  if (!app) start();
  const mine = last.then(() => new Promise((resolve, reject) => {
    answered = (said) => ('error' in said ? reject(new Error(said.error)) : resolve(said.ok));
    app.ports.ask.send(request);
  }));
  last = mine.catch(() => {});
  return mine;
}

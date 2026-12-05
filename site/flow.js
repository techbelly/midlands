// A paint's stream taken through Nile processes by name: what host.js does
// for the picture page, apart from it so that a test can do the same
// without a browser.
//
// `nile` is a compiled library's processes (runtime/cpu/api.ts). A paint is
// { parts, each, then }, and a stage is { process, params }.

const throughIn = (nile) => (tokens, stage) => nile[stage.process](stage.params).run(tokens);

// A paint's stream, stage by stage, as far as asked. Its parts go through
// the `each` stages one by one (a stroke's subpaths: the stroker caps a
// path where its stream ends) and are joined for the `then` stages.
export function flow(nile, { parts, each, then }, stages = each.length + then.length) {
  const through = throughIn(nile);
  const counts = [parts.reduce((sum, part) => sum + part.length, 0)];
  let streams = parts;
  for (const stage of each.slice(0, stages)) {
    streams = streams.map((tokens) => through(tokens, stage));
    counts.push(streams.reduce((sum, tokens) => sum + tokens.length, 0));
  }
  let tokens = streams.flat();
  for (const stage of then.slice(0, Math.max(0, stages - each.length))) {
    tokens = through(tokens, stage);
    counts.push(tokens.length);
  }
  return { tokens, counts };
}

// A layer's pixels: those of its paints, one paint after another, taken
// through the `mix` stages, the last of which says each pixel once.
export function mixed(nile, flows, mix) {
  return mix.reduce(throughIn(nile), flows.flatMap((one) => one.tokens));
}

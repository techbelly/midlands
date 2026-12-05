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

// Pixels mixed as they are painted: `take` hands over a paint's pixels,
// and `end` gives what they come to. The `mix` stages take pixels front
// first, so what is in front must be taken first. Nothing is held between
// one `take` and the next but what the stages themselves keep. (The pixels
// are pushed one by one: a process handed a whole array remembers its
// answer for that array, and this is a stream that comes in parts.)
export function mixing(nile, mix) {
  const ops = mix.map((stage) => nile[stage.process](stage.params));
  const pixels = [];
  ops.forEach((op, i) => op.setEmit(i + 1 < ops.length ? (t) => ops[i + 1].push(t) : (t) => void pixels.push(t)));
  return {
    take(tokens) {
      for (const token of tokens) ops[0].push(token);
    },
    end() {
      for (const op of ops) op.end();
      return pixels;
    },
  };
}

// A layer's paints are listed as they are painted, the last in front: so
// the last is taken first.
export function takeFrontFirst(taking, flows) {
  for (let i = flows.length - 1; i >= 0; i--) taking.take(flows[i].tokens);
}

// A layer's pixels: those of its paints, mixed.
export function mixed(nile, flows, mix) {
  const layer = mixing(nile, mix);
  takeFrontFirst(layer, flows);
  return layer.end();
}

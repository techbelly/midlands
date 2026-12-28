// Takes a paint's stream through a compiled library's processes by name; needs no browser.

const throughIn = (nile) => (tokens, stage) => nile[stage.process](stage.params).run(tokens);

// A paint's tokens after so many of its stages, and their count before the first stage and after each.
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

// Pixels mixed as they are painted: `take` a paint's pixels, front first; `end` gives what they come to.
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

// `flows` are a layer's paints as they are painted, the last in front.
export function takeFrontFirst(taking, flows) {
  for (let i = flows.length - 1; i >= 0; i--) taking.take(flows[i].tokens);
}

// A layer's pixels: those of its paints, mixed.
export function mixed(nile, flows, mix) {
  const layer = mixing(nile, mix);
  takeFrontFirst(layer, flows);
  return layer.end();
}

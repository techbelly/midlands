export type Token = number[];
export type Emit = (t: Token) => void;

// Takes tokens one at a time (or a batch), is told the end of the stream, and emits to whoever asked.
export interface Op {
  push(t: Token): void;
  end(): void;
  setEmit(e: Emit): void;
  pushAll?(ts: Token[]): void;
  setEmitAll?(e: (ts: Token[]) => void): void;
  whole?(): Token[] | null;
}

export function identity(): Op {
  let emit: Emit = () => {};
  return {
    push: (t) => emit(t),
    end: () => {},
    setEmit: (e) => {
      emit = e;
    },
  };
}

function compose(a: Op, b: Op): Op {
  a.setEmit((t) => b.push(t));
  if (a.setEmitAll && b.pushAll) a.setEmitAll((ts) => b.pushAll!(ts));
  return {
    push: (t) => a.push(t),
    ...(a.pushAll ? { pushAll: (ts: Token[]) => a.pushAll!(ts) } : {}),
    end: () => {
      a.end();
      b.end();
    },
    setEmit: (e) => b.setEmit(e),
    ...(b.setEmitAll ? { setEmitAll: (e: (ts: Token[]) => void) => b.setEmitAll!(e) } : {}),
  };
}

export function pipeline(ops: Op[]): Op {
  if (ops.length === 0) return identity();
  return ops.reduce((acc, op) => compose(acc, op));
}

// push(token) returns exactly the outputs that token produced; end() what the stream's end emits.
export interface Streamer {
  push(t: Token): Token[];
  end(): Token[];
}

export function streamer(op: Op): Streamer {
  let buffer: Token[] = [];
  op.setEmit((t) => buffer.push(t));
  return {
    push(t) {
      buffer = [];
      op.push(t);
      return buffer;
    },
    end() {
      buffer = [];
      op.end();
      return buffer;
    },
  };
}

export function run(op: Op, tokens: Token[]): Token[] {
  const out: Token[] = [];
  op.setEmit((t) => out.push(t));
  if (op.pushAll) op.pushAll(tokens);
  else for (const t of tokens) op.push(t);
  op.end();
  return op.whole?.() ?? out;
}

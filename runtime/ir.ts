// A scalar expression in a kernel: param, state and input index flattened slots.
export type ScalarExpr =
  | { k: 'const'; value: number }
  | { k: 'param'; index: number }
  | { k: 'state'; index: number }
  | { k: 'input'; index: number }
  | { k: 'local'; name: string }
  | { k: 'bin'; op: BinOpName; a: ScalarExpr; b: ScalarExpr }
  | { k: 'un'; op: UnOpName; a: ScalarExpr }
  | { k: 'select'; cond: ScalarExpr; then: ScalarExpr; else: ScalarExpr };

export type BinOpName =
  | 'add' | 'sub' | 'mul' | 'div'
  | 'lt' | 'le' | 'gt' | 'ge' | 'eq' | 'ne'
  | 'and' | 'or';
export type UnOpName = 'neg' | 'not' | 'sqrt' | 'floor' | 'ceil';

// emit has exactly outputWidth values, feed exactly inputWidth; after a tail feed nothing runs.
export type Statement =
  | { k: 'let'; name: string; expr: ScalarExpr }
  | { k: 'assign'; name: string; expr: ScalarExpr }
  | { k: 'if'; cond: ScalarExpr; then: Statement[]; else: Statement[] }
  | { k: 'emit'; values: ScalarExpr[] }
  | { k: 'feed'; values: ScalarExpr[]; tail?: true }
  | { k: 'setState'; index: number; expr: ScalarExpr };

// A kernel in scalar statements: the prologue runs once before any input, the flush at end of stream.
export interface KernelIR {
  k: 'kernel';
  name: string;
  paramWidth: number;
  inputWidth: number;
  outputWidth: number;
  stateInit: ScalarExpr[];
  prologue: Statement[];
  body: Statement[];
  flush: Statement[];
  access?: {
    scan?: { keys: number[]; op: string; identity: number };
    window?: { key: number | null };
  };
}

// A pipeline definition: stage arguments are scalar expressions over the flattened parameter slots.
export interface PipelineIR {
  k: 'pipeline';
  name: string;
  paramWidth: number;
  stages: StageIR[];
}
// keyIndexes are flattened field offsets, major first; a reduceBy op reads locals '#ra' and '#rb'.
export type StageIR =
  | { k: 'stage'; name: string; args: ScalarExpr[][] }
  | { k: 'sortBy'; keyIndexes: number[] }
  | { k: 'identity' }
  | { k: 'reverse' }
  | { k: 'dupCat'; branches: [StageIR[], StageIR[]] }
  | { k: 'dupZip'; branches: [StageIR[], StageIR[]] }
  | { k: 'groupBy'; keyIndexes: number[]; stable: boolean }
  | { k: 'reduceBy'; width: number; keyIndexes: number[]; fields: { index: number; op: ScalarExpr }[] };

// A pipeline after fusion: nested pipelines inlined and consecutive kernels grouped into runs.
export interface FusedIR {
  k: 'fused';
  name: string;
  paramWidth: number;
  runs: FusedRun[];
}
export type WholeStreamStage = Exclude<StageIR, { k: 'stage' }>;
export type FusedRun =
  | { k: 'kernels'; stages: FusedStage[] }
  | WholeStreamStage;
export interface FusedStage {
  name: string;
  kernel: KernelIR;
  args: ScalarExpr[][];
}

export type ProcessIR = KernelIR | PipelineIR | FusedIR;

// A compiled library; host lists the processes declared by signature alone, which the host provides.
export interface ModuleIR {
  processes: ProcessIR[];
  host: HostProcess[];
  signatures: Record<string, ParamSig[]>;
  types: Record<string, TokenLayout>;
}

export interface HostProcess {
  name: string;
  paramWidth: number;
  inputWidth: number;
  outputWidth: number;
}

export interface ParamSig {
  name: string;
  width: number;
}

// A record type's fields by path (dotted for nested records: 'Z.A.x'), each at its flattened offset.
export interface TokenLayout {
  width: number;
  fields: Record<string, { at: number; width: number }>;
}

// Throws when the module has no such process, or has one that is a pipeline.
export function kernelOf(mod: ModuleIR, name: string): KernelIR {
  const p = mod.processes.find((p) => p.name === name);
  if (!p || p.k !== 'kernel') throw new Error(`'${name}' is not a kernel`);
  return p;
}

function operands(e: ScalarExpr): ScalarExpr[] {
  switch (e.k) {
    case 'bin': return [e.a, e.b];
    case 'un': return [e.a];
    case 'select': return [e.cond, e.then, e.else];
    default: return [];
  }
}

function* allNodes(e: ScalarExpr): Generator<ScalarExpr> {
  yield e;
  for (const x of operands(e)) yield* allNodes(x);
}

// The expressions a statement holds itself: of an if, its condition and not its branches.
function statementExprs(s: Statement): ScalarExpr[] {
  switch (s.k) {
    case 'if': return [s.cond];
    case 'emit': case 'feed': return s.values;
    default: return [s.expr];
  }
}

// Every statement, including those nested in if branches.
export function* allStatements(list: Statement[]): Generator<Statement> {
  for (const s of list) {
    yield s;
    if (s.k === 'if') {
      yield* allStatements(s.then);
      yield* allStatements(s.else);
    }
  }
}

export function localReads(statements: Statement[]): Map<string, number> {
  const reads = new Map<string, number>();
  for (const s of allStatements(statements)) for (const e of statementExprs(s)) for (const x of allNodes(e)) if (x.k === 'local') reads.set(x.name, (reads.get(x.name) ?? 0) + 1);
  return reads;
}

// A kernel's static size in operations (bin, un, select): statements and state initializers together.
export function kernelOpCount(k: KernelIR): number {
  const ops = (e: ScalarExpr): number => [...allNodes(e)].filter((x) => operands(x).length > 0).length;
  let n = k.stateInit.reduce((m, e) => m + ops(e), 0);
  for (const s of allStatements([...k.prologue, ...k.body, ...k.flush])) for (const e of statementExprs(s)) n += ops(e);
  return n;
}

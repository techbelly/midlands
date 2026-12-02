// The tiger demo shell: zoom/pan state and canvas plumbing. The pipeline is
// Umgeni-compiled (nl/vector.nl-lib).

import { parseSvg, type Svg } from './src/vector/svg.js';
import type { Api } from './src/vector/draw.js';
import { paintPaths, tigerPaths, toBatches, type TigerPath } from './src/vector/tiger.js';
import type { Plan } from '../umgeni/src/gpu/plan.js';
import { createPresenter, framePlan } from '../umgeni/src/gpu/present.js';
import { configureCanvas, gpuBuilt, showOnly, type GpuCanvas, whitePage } from './src/page.js';
import { nile, nileWasm, sources, RasterizePixelsPlan, RasterizePixelsExactPlan } from './nl/vector.nl-lib';
import svgSrc from './tiger.svg';
// The tiger with its filled paths made of fewer cubics: to two tolerances,
// and to half of each path's (tools/simplify-tiger.ts wrote them, by the
// rasterizer's derivative).
import within4 from './tiger-within-04.svg';
import within25 from './tiger-within-25.svg';
import half from './tiger-half.svg';
import { quoteNile } from './src/quote.js';
import { frameScheduler } from './src/schedule.js';
import { Resolution } from './src/resolution.js';
import { Rasterizer } from './src/rasterizer.js';

// The Nile the page runs, quoted; said again when the rasterizer changes.
const quote = () => {
  (document.getElementById('nile') as HTMLElement).textContent = quoteNile(
    sources,
    rasterizer.quoted(['PathCubics', 'SvgFillBeziers', 'SvgStroke', 'StrokeOutline', 'StrokeBezierPath', 'ClipBeziers', 'RasterizeParallel', 'RasterizePixels', 'RasterizeBy', 'EdgeSums', 'PaintSpans']),
  );
};

// The tiger as drawn, and each simpler one once it is asked for.
const SOURCES: Record<string, string> = { drawn: svgSrc, '4': within4, '25': within25, half };
const parsed = new Map<string, Svg>();
const tigerOf = (which: string): Svg => {
  if (!parsed.has(which)) parsed.set(which, parseSvg(SOURCES[which], nile));
  return parsed.get(which)!;
};
const cubicsOf = (svg: Svg) => svg.paths.reduce((a, p) => a + p.cubics.length, 0);

const canvas = document.getElementById('view') as HTMLCanvasElement;
const canvasGpu = document.getElementById('viewgpu') as HTMLCanvasElement;
const modeEl = document.getElementById('mode') as HTMLSelectElement;
const pathsEl = document.getElementById('paths') as HTMLSelectElement;
// The menu says how many cubics each tiger is made of, counted here.
for (const option of pathsEl.options) option.textContent += ` (${cubicsOf(tigerOf(option.value)).toLocaleString()} cubics)`;
const statsEl = document.getElementById('stats')!;
const perfEl = document.getElementById('perf')!;
// The viewBox is 900 across: `base` fits it to the canvas as drawn (its
// declared size, or device resolution; see draw).
const base = () => Math.min(canvas.width, canvas.height) / 900;

// A back end rasterizes and composites the paths, and resolves to its time
// in ms. Each is built once from the compiled library and the canvas it
// draws on — the same Nile either way: RasterizeParallel → PaintSpans as
// JS for the CPU, RasterizePixels as WGSL lowered from its IR for the GPU
// (or the exact rasterizer's two pipelines, when the page's option is on).
type BackEnd = (paths: TigerPath[]) => Promise<number>;

function cpuBackEnd(nile: Api, ctx: CanvasRenderingContext2D): BackEnd {
  return async (paths) => {
    const t0 = performance.now();
    const { width, height } = ctx.canvas;
    const img = whitePage(ctx, width, height);
    paintPaths(img, nile, paths, rasterizer.spans('RasterizeParallel'));
    ctx.putImageData(img, 0, 0);
    return performance.now() - t0;
  };
}

// The GPU's plan is built for the canvas's size: gpuFor below rebuilds the
// back end when that changes, and disposes the old one.
interface GpuBackEnd { run: BackEnd; dispose: () => void }
function gpuBackEnd(plan: Plan, { device, context, format }: GpuCanvas): GpuBackEnd {
  const { width, height } = context.canvas;
  const presenter = createPresenter(device, framePlan(plan, width, height), { format }); // WGSL lowered when the page was built
  const run: BackEnd = async (paths) => {
    const t0 = performance.now();
    presenter.frame(toBatches(paths), context.getCurrentTexture().createView());
    // The GPU runs after submit; wait for it, so the next frame starts on a
    // free GPU and the figures add up to what a frame really takes.
    await device.queue.onSubmittedWorkDone();
    return performance.now() - t0;
  };
  return { run, dispose: () => presenter.dispose() };
}

const ctx = canvas.getContext('2d')!;
const cpu = cpuBackEnd(nile, ctx);
const wasm = cpuBackEnd(nileWasm, ctx);

// The GPU back end is built on first use, if WebGPU is there, and again
// when the canvas changes size or the rasterizer changes.
const gpuFor = gpuBuilt((device, key: { width: number; height: number; exact: boolean }) => {
  const target = configureCanvas(device, canvasGpu);
  return target && gpuBackEnd(key.exact ? RasterizePixelsExactPlan : RasterizePixelsPlan, target);
});
const ensureGpu = async (): Promise<BackEnd | null> =>
  (await gpuFor({ width: canvasGpu.width, height: canvasGpu.height, exact: rasterizer.exact }))?.run ?? null;

// What the renderer menu's entries mean: which Nile runs the front half,
// which back end finishes the frame (null when this browser has no GPU),
// on which canvas, and how the timings name them.
interface Mode {
  front: Api;
  frontLabel: string;
  back: () => Promise<BackEnd | null>;
  backLabel: string;
  canvas: HTMLCanvasElement;
}
const MODES: Record<string, Mode> = {
  cpu: { front: nile, frontLabel: 'JS', back: async () => cpu, backLabel: 'CPU JS', canvas },
  wasm: { front: nileWasm, frontLabel: 'wasm', back: async () => wasm, backLabel: 'CPU wasm', canvas },
  gpu: { front: nile, frontLabel: 'JS', back: ensureGpu, backLabel: 'GPU', canvas: canvasGpu },
};

// View state: the viewBox point (fx, fy) sits at the canvas centre, scaled by z.
let z = 1;
let fx = 450;
let fy = 450;
const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
const viewMatrix = (): number[] => {
  const s = base() * z;
  return [s, 0, 0, s, canvas.width / 2 - s * fx, canvas.height / 2 - s * fy];
};

// The front half (geometry, compiled Nile on the CPU) is the same in every
// mode; only the back end — rasterize and composite — differs.
async function draw(): Promise<void> {
  resolution.fit(canvas);
  resolution.fit(canvasGpu);
  let mode = MODES[modeEl.value];
  let backEnd = await mode.back();
  if (!backEnd) { // the fallback when WebGPU is unavailable
    modeEl.value = 'cpu';
    mode = MODES.cpu;
    backEnd = cpu;
  }
  showOnly(mode.canvas, canvas, canvasGpu);

  const t0 = performance.now();
  const tiger = tigerOf(pathsEl.value);
  const paths = tigerPaths(tiger, viewMatrix(), mode.front, canvas.width, canvas.height);
  const frontMs = performance.now() - t0;
  const backMs = await backEnd(paths);
  statsEl.textContent = `${tiger.paths.length} paths · ${cubicsOf(tiger).toLocaleString()} cubics${pathsEl.value === 'drawn' ? '' : ` of the ${cubicsOf(tigerOf('drawn')).toLocaleString()} drawn`} · ${z.toFixed(1)}× · ${resolution.label(canvas.width, canvas.height)}`;
  perfEl.textContent =
    `front (CPU Nile, ${mode.frontLabel}) ${frontMs.toFixed(0)} ms + raster & composite (${mode.backLabel}, ${rasterizer.label}) ${backMs.toFixed(0)} ms ` +
    `= ${(frontMs + backMs).toFixed(0)} ms a frame`;
}

const scheduleDraw = frameScheduler(draw);
const resolution = new Resolution(scheduleDraw);
const rasterizer = new Rasterizer(() => {
  quote();
  scheduleDraw();
});
quote();

// View controls, attached to BOTH canvases (only one is visible at a time;
// the GPU canvas needs its own listeners too). Double-click cycles the zoom
// 100% → 200% → 400% → 100%, anchored at the click point; drag pans.
// Pinch-zoom is disabled (trackpad pinch arrives as ctrl+wheel, which we
// swallow; touch pinch is already suppressed by `touch-action: none`).
function addViewControls(el: HTMLCanvasElement): void {
  el.addEventListener('dblclick', (e) => {
    e.preventDefault();
    const r = el.getBoundingClientRect();
    const mx = ((e.clientX - r.left) * el.width) / r.width;
    const my = ((e.clientY - r.top) * el.height) / r.height;
    const s = base() * z;
    const vx = fx + (mx - el.width / 2) / s;
    const vy = fy + (my - el.height / 2) / s;
    z = z >= 4 ? 1 : clamp(z * 2, 1, 4);
    const s2 = base() * z;
    fx = vx - (mx - el.width / 2) / s2;
    fy = vy - (my - el.height / 2) / s2;
    scheduleDraw();
  });
  el.addEventListener('wheel', (e) => {
    if (e.ctrlKey) e.preventDefault(); // trackpad pinch: do nothing, quietly
  }, { passive: false });

  let dragging = false;
  let lastX = 0;
  let lastY = 0;
  el.addEventListener('pointerdown', (e) => {
    dragging = true;
    lastX = e.clientX;
    lastY = e.clientY;
    el.setPointerCapture(e.pointerId);
  });
  el.addEventListener('pointermove', (e) => {
    if (!dragging) return;
    const r = el.getBoundingClientRect();
    const s = (base() * z * r.width) / el.width;
    fx -= (e.clientX - lastX) / s;
    fy -= (e.clientY - lastY) / s;
    lastX = e.clientX;
    lastY = e.clientY;
    scheduleDraw();
  });
  el.addEventListener('pointerup', () => {
    dragging = false;
  });
}
addViewControls(canvas);
addViewControls(canvasGpu);

modeEl.addEventListener('change', scheduleDraw);
pathsEl.addEventListener('change', scheduleDraw);
perfEl.textContent = 'rendering…';
scheduleDraw();

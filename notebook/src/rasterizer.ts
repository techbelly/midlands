// The rasterizer as an option on a page (the `exact` checkbox): gezira's, or roda's exact one.
export class Rasterizer {
  private readonly box: HTMLInputElement | null;

  constructor(onChange: () => void) {
    this.box = document.getElementById('exact') as HTMLInputElement | null;
    this.box?.addEventListener('change', onChange);
  }

  get exact(): boolean {
    return this.box?.checked ?? false;
  }

  /** The pipeline giving coverage spans: the exact one, or the page's own. */
  spans<Usual extends string>(usual: Usual): Usual | 'RasterizeExact' {
    return this.exact ? 'RasterizeExact' : usual;
  }

  get pixels(): 'RasterizePixels' | 'RasterizePixelsExact' {
    return this.exact ? 'RasterizePixelsExact' : 'RasterizePixels';
  }

  /** The names a page quotes, its usual rasterizer's replaced by the exact one's when that runs. */
  quoted(names: string[]): string[] {
    if (!this.exact) return names;
    const usual = new Set(['Rasterize', 'RasterizeParallel', 'RasterizePixels']);
    const at = names.findIndex((n) => usual.has(n));
    const rest = names.filter((n) => !usual.has(n));
    if (at < 0) return names;
    const exact = ['MonotoneBeziers', 'DecomposeExact', 'RasterizeExact', ...(names.includes('RasterizePixels') ? ['RasterizePixelsExact'] : []), 'RasterizeBy', 'EdgeSums'];
    return [...rest.slice(0, at), ...exact.filter((n) => !rest.includes(n)), ...rest.slice(at)];
  }

  get label(): string {
    return this.exact ? 'exact rasterizer' : "gezira's rasterizer";
  }
}

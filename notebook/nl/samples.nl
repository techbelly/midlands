-- Cairo's linear gradient from (0, 0) to (0, 256), white to black.
Sky : Texture
    ⇒ LinearGradient ((0, 0), (0, 256)) → PadGradient →
      ApplyColorSpans (ColorSpan ((1, 1, 1, 1), (1, 0, 0, 0), 1))

-- A radial gradient's distance with the inner circle's share, r0, taken off first.
FromInner (r0 : Real) : Real >> Real
    ∀ s
        >> (s - r0) / (1 - r0)

Sun : Texture
    ⇒ RadialGradient ((102.4, 102.4), 128) → FromInner (0.2) → PadGradient →
      ApplyColorSpans (ColorSpan ((1, 1, 1, 1), (1, 0, 0, 0), 1))

PaintSky (min, max : Point) : Bezier >> PaintedPixel
    ⇒ ClipBeziers (min, max) → RasterizeParallel → ApplyTexture (Sky)

PaintSun (min, max : Point) : Bezier >> PaintedPixel
    ⇒ ClipBeziers (min, max) → RasterizeParallel → ApplyTexture (Sun)

FillWinding (min, max : Point) : Bezier >> CoverageSpan
    ⇒ ClipBeziers (min, max) → RasterizeParallel

FillEvenOdd (min, max : Point) : Bezier >> CoverageSpan
    ⇒ ClipBeziers (min, max) → RasterizeEvenOdd

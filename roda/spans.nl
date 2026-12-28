-- A pixel to paint: its colour, premultiplied, and the pixel with its coverage.
PaintedPixel <: (C : Color, P : CoveragePoint)

PaintSpans (C : Color) : CoverageSpan >> PaintedPixel
    ⇒ ExpandSpans → ColorPoints (C)

ColorPoints (C : Color) : CoveragePoint >> (Color, CoveragePoint)
    D = (C.a, C.a × C.r, C.a × C.g, C.a × C.b)
    ∀ P
        >> (D, P)

-- A pixel with a coverage s, its square q, and n, how many shapes gave it.
CountedPixel <: (x, y, s, q, n : Real)

CountPixels : CoveragePoint >> CountedPixel
    ∀ (x, y, c, _)
        >> (x, y, c, c × c, 1)

BothCovered : CountedPixel >> CoveragePoint
    ∀ (x, y, s, q, n)
        if n = 2
            c = (s × s - q) / 2
            >> (x, y, c, 1 - c)

-- The pixels two shapes both cover, from the spans of both in one stream.
Intersect : CoverageSpan >> CoveragePoint
    ⇒ ExpandSpans → CountPixels → GroupBy (@y, @x) → ReduceBy (@y, @x; s ⊕ +, q ⊕ +, n ⊕ +) → BothCovered

ClipPaint (C : Color) : CoverageSpan >> PaintedPixel
    ⇒ Intersect → ColorPoints (C)

Masked : (Color, CoveragePoint) >> CoveragePoint
    ∀ (C, P)
        >> (P.x, P.y, P.c × C.a, 1 - P.c × C.a)

MaskSpans (t : Texture) : CoverageSpan >> CoveragePoint
    ⇒ ApplyTexture (t) → Masked

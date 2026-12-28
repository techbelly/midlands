-- The even-odd rule: a winding folded into a triangle wave, 1 → 1, 2 → 0, 3 → 1.
∿(c : Real) : Real
    { 2 - |c| % 2 if |c| % 2 > 1, |c| % 2 }

SpansOfEvenOdd : WindPix >> CoverageSpan
    ∀ p ∷ q by @y
        >> (p.x, p.y, ∿ p.c, 1)
        >> (p.x + 1, p.y, ∿ p.w, q.x - p.x - 1)
    ∀ p ∷ ∅
        >> (p.x, p.y, ∿ p.c, 1)

RasterizeEvenOdd : Bezier >> CoverageSpan
    ⇒ RasterizeBy (DecomposeBeziers, SpansOfEvenOdd)

RasterizePixelsEvenOdd : Bezier >> CoveragePoint
    ⇒ RasterizeEvenOdd → ExpandSpans

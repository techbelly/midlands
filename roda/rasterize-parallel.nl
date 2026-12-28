WindPix <: (x, y, c, w : Real)

WindScan : EdgeSample >> WindPix
    ∀ (x, y, a, h) with H = +[ h ] by @y
        >> (x, y, H + a, H + h)

SpansOf : WindPix >> CoverageSpan
    ∀ p ∷ q by @y
        >> (p.x, p.y, |p.c| ◁ 1, 1)
        >> (p.x + 1, p.y, |p.w| ◁ 1, q.x - p.x - 1)
    ∀ p ∷ ∅
        >> (p.x, p.y, |p.c| ◁ 1, 1)

Cutting :: Bezier >> EdgeSample
Winding :: WindPix >> CoverageSpan

EdgeSums (cut : Cutting) : Bezier >> EdgeSample
    ⇒ cut → GroupBy (@y, @x) → ReduceBy (@y, @x; a ⊕ +, h ⊕ +)

RasterizeBy (cut : Cutting, fill : Winding) : Bezier >> CoverageSpan
    ⇒ EdgeSums (cut) → WindScan → fill

RasterizeParallel : Bezier >> CoverageSpan
    ⇒ RasterizeBy (DecomposeBeziers, SpansOf)

RasterizePixels : Bezier >> CoveragePoint
    ⇒ RasterizeParallel → ExpandSpans

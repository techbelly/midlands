-- closeAll says whether a subpath left open is closed, as it is when a shape is filled.
ShapeCubics (closeAll : Real) : PathCommand >> Cubic
    ⇒ PathCubics (closeAll) → Cubics

Cubics : PathCubic >> Cubic
    ∀ (Z, _)
        >> Z

-- The rest of gezira's Rasterize once the curves are cut into edge samples.
SpansInRows : EdgeSample >> CoverageSpan
    ⇒ SortBy (@x) → SortBy (@y) → CombineEdgeSamples

-- The picture page's own Nile. ShapeCubics takes a path, as an SVG file
-- writes it, to cubics. SpansInRows is the second half of gezira's
-- Rasterize. Everything else the page runs is gezira's or roda's, a stage
-- at a time, so that it can say how much flows between them.

-- A path's cubics, without the number of the subpath each is in.
-- PathCubics (svg.nl) reads the path's commands; closeAll says whether a
-- subpath left open is closed, as it is when a shape is filled.
ShapeCubics (closeAll : Real) : PathCommand >> Cubic
    ⇒ PathCubics (closeAll) → Cubics

Cubics : PathCubic >> Cubic
    ∀ (Z, _)
        >> Z

-- The rest of gezira's Rasterize once the curves are cut into edge
-- samples: the samples put in rows, and added up along each row.
SpansInRows : EdgeSample >> CoverageSpan
    ⇒ SortBy (@x) → SortBy (@y) → CombineEdgeSamples

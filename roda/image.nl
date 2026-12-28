-- The host supplies this: the premultiplied colour of image img under a point, transparent outside it.
ReadImage :: (img : Real) : Point >> Color

PaintImage (M : Matrix, img : Real) : CoverageSpan >> PaintedPixel
    ⇒ ApplyTexture (TransformPoints (⁻¹ M) → BilinearFilter (ReadImage (img)))

PaintImageRepeat (M, Mp : Matrix, D : Point, img : Real) : CoverageSpan >> PaintedPixel
    ⇒ ApplyTexture (TransformPoints (Mp ∘ ⁻¹ M) → RepeatTexture (D) → BilinearFilter (ReadImage (img)))

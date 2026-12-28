-- first marks the token the pen advances on; kind is 0 glyph, 1 space, 2 break; rest is for WordWidths.
GlyphBezier <: (Z : Bezier, adv, first, kind, rest : Real)

-- Run over the stream backwards, it gives each glyph the width left in its word, in rest.
WordWidths : GlyphBezier >> GlyphBezier
    r = 0
    ∀ (Z, adv, first, kind, _)
        if kind > 0
            r' = 0
        else if first
            r' = r + adv
        >> (Z, adv, first, kind, r')

-- Lines w wide and lh apart, broken before a word that would overrun.
LayoutGlyphs (w, lh : Real) : GlyphBezier >> Bezier
    px = 0
    py = 0
    pa = 0
    inWord = 0
    ∀ (Z, adv, first, kind, rest)
        if first
            nx = px + pa
            wordStart = ¬ inWord ∧ kind = 0
            if kind = 2 ∨ (nx > 0 ∧ kind = 0 ∧ ((wordStart ∧ nx + rest > w) ∨ nx + adv > w))
                px' = 0
                py' = py + lh
            else
                px' = nx
            pa' = { 0 if kind = 2, adv }
            inWord' = kind = 0
        P = (px', py') : Point
        >> (Z.A + P, Z.B + P, Z.C + P)

TextLayout (w, lh : Real) : GlyphBezier >> Bezier
    ⇒ Reverse → WordWidths → Reverse → LayoutGlyphs (w, lh)

-- M maps em units to pixels; min, max is the clip rectangle.
PlaceBeziers (M : Matrix, min, max : Point) : Bezier >> Bezier
    ⇒ TransformBeziers (M) → ClipBeziers (min, max)

TextBeziers (w, lh : Real, M : Matrix, min, max : Point) : GlyphBezier >> Bezier
    ⇒ TextLayout (w, lh) → PlaceBeziers (M, min, max)

TextSpans (w, lh : Real, M : Matrix, min, max : Point) : GlyphBezier >> CoverageSpan
    ⇒ TextBeziers (w, lh, M, min, max) → Rasterize

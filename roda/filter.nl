-- The pixel at (x, y) asks for the colour at P, to count w times.
Ask <: (x, y, w : Real, P : Point)

-- Whose ask it is and how much it counts.
Asker <: (x, y, w : Real)

PointMap :: Point >> Point

AskAtPixels : CoveragePoint >> Ask
    ∀ (x, y, c, _)
        >> (x, y, c, (x, y))

AskerOf : Ask >> Asker
    ∀ (x, y, w, _)
        >> (x, y, w)

PointOf : Ask >> Point
    ∀ (_, _, _, P)
        >> P

AskElsewhere (m : PointMap) : Ask >> Ask
    ⇒ DupZip (AskerOf, PointOf → m)

AskBilinear : Ask >> Ask
    ∀ (x, y, w, P)
        S = ⌊ P - 0.5 ⌋ + 0.5
        F = P - ⌊ P - 0.5 ⌋ - 0.5
        u = F.x
        v = F.y
        >> (x, y, w × ((1 - u) × (1 - v)), S)
        >> (x, y, w × (u × (1 - v)), (S.x + 1, S.y))
        >> (x, y, w × ((1 - u) × v), (S.x, S.y + 1))
        >> (x, y, w × (u × v), (S.x + 1, S.y + 1))

-- Five asks along D, a pixel apart, weighted as gezira's GaussianBlur5x1 weights them.
AskBlur5 (f : Real, D : Vector) : Ask >> Ask
    a = 16 × f
    s = 16 + 5 × a
    ∀ (x, y, w, P)
        >> (x, y, w × ((a + 1) / s), P - 2 × D)
        >> (x, y, w × ((a + 4) / s), P - D)
        >> (x, y, w × ((a + 6) / s), P)
        >> (x, y, w × ((a + 4) / s), P + D)
        >> (x, y, w × ((a + 1) / s), P + 2 × D)

Weighed : (Asker, Color) >> Pixel
    ∀ ((x, y, w), C)
        >> (x, y, C × w)

-- What each pixel's asks come to: t read at every point asked for, the answers added up by pixel.
Answer (t : Texture) : Ask >> Pixel
    ⇒ DupZip (AskerOf, PointOf → t) → Weighed → GroupBy (@y, @x) → ReduceBy (@y, @x; C ⊕ +)

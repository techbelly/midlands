Ends <: (A, B : Point)

-- P kept within the rectangle of two points.
(P : Point) ⊓ (E : Ends) : Point
    (P ▷ (E.A ◁ E.B)) ◁ (E.A ▷ E.B)

-- The point t of the way from E.A to E.B, kept between them.
(E : Ends) ⇢ (t : Real) : Point
    (E.A + (E.B - E.A) × t) ⊓ E

MonotoneBeziers : Bezier >> Bezier
    ∀ (A, B, C)
        turns = (B - A) × (C - B) < 0
        if turns.x ∨ turns.y
            T     = (A - B) / ((A - 2 × B + C) ? 1)
            t     = { T.x if turns.x, T.y }
            level = (turns.x, ¬turns.x) : Point
            AB    = (A, B) ⇢ t
            BC    = (B, C) ⇢ t
            M     = (AB, BC) ⇢ t
            << (M, { M if level, BC }, C) << (A, { M if level, AB }, M)
        else
            >> (A, B, C)

-- For pieces that each run one way in x and in y, as MonotoneBeziers leaves them.
DecomposeExact : Bezier >> EdgeSample
    ∀ (A, B, C)
        K       = { ⌊ A ⌋ + 1 if A < C, ⌈ A ⌉ - 1 }
        crosses = ((A < K ∧ K < C) ∨ (C < K ∧ K < A)) ∧ (C - C = 0)
        if crosses.x ∨ crosses.y
            a  = A - 2 × B + C
            b  = 2 × (B - A)
            s  = { 1 if A < C, -1 }
            T  = 2 × (K - A) / ((b + s × √((b × b - 4 × a × (A - K)) ▷ 0)) ? 1)
            t  = { T.x if crosses.x, T.y }
            on = (crosses.x, ¬crosses.x) : Point
            AB = (A, B) ⇢ t
            BC = (B, C) ⇢ t
            M  = { K if on, (AB, BC) ⇢ t }
            << (M, BC ⊓ (M, C), C) << (A, AB ⊓ (A, M), M)
        else
            P = ⌊ A ⌋ ◁ ⌊ C ⌋
            u = P.x + 1 - A.x
            v = P.x + 1 - B.x
            w = P.x + 1 - C.x
            >> (P.x + 1/2, P.y + 1/2,
                (B.y - A.y) × (u / 2 + v / 3 + w / 6) + (C.y - B.y) × (u / 6 + v / 3 + w / 2),
                C.y - A.y)

RasterizeExact : Bezier >> CoverageSpan
    ⇒ RasterizeBy (MonotoneBeziers → DecomposeExact, SpansOf)

RasterizePixelsExact : Bezier >> CoveragePoint
    ⇒ RasterizeExact → ExpandSpans

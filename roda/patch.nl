-- A Coons patch: T and B run left to right, L and R top to bottom, a colour a corner; d starts at 0.
Patch <: (T, B, L, R : Cubic, C00, C10, C01, C11 : Color, d : Real)
Piece <: (x, y, a, ca, cr, cg, cb : Real)

-- The first half of a cubic; ◑ is the second.
◐(Z : Cubic) : Cubic
    (Z.A, Z.A ~ Z.B, (Z.A ~ Z.B) ~ (Z.B ~ Z.C), ((Z.A ~ Z.B) ~ (Z.B ~ Z.C)) ~ ((Z.B ~ Z.C) ~ (Z.C ~ Z.D)))

◑(Z : Cubic) : Cubic
    (((Z.A ~ Z.B) ~ (Z.B ~ Z.C)) ~ ((Z.B ~ Z.C) ~ (Z.C ~ Z.D)), (Z.B ~ Z.C) ~ (Z.C ~ Z.D), Z.C ~ Z.D, Z.D)

SplitPatches : Patch >> Piece
    ∀ (T, B, L, R, C00, C10, C01, C11, d)
        lo = T.A ◁ T.B ◁ T.C ◁ T.D ◁ B.A ◁ B.B ◁ B.C ◁ B.D ◁ L.B ◁ L.C ◁ R.B ◁ R.C
        hi = T.A ▷ T.B ▷ T.C ▷ T.D ▷ B.A ▷ B.B ▷ B.C ▷ B.D ▷ L.B ▷ L.C ▷ R.B ▷ R.C
        s = hi - lo
        inside = ⌊ lo ⌋ ≥ ⌈ hi ⌉ - 1
        if (inside.x ∧ inside.y) ∨ (s.x ≤ 1/16 ∧ s.y ≤ 1/16) ∨ d ≥ 32
            P = ⌊ (T.A + T.D + B.A + B.D) / 4 ⌋ + 0.5
            a = | (T.A.x × T.D.y - T.D.x × T.A.y) + (T.D.x × B.D.y - B.D.x × T.D.y) + (B.D.x × B.A.y - B.A.x × B.D.y) + (B.A.x × T.A.y - T.A.x × B.A.y) | / 2
            C = (C00 + C10 + C01 + C11) / 4
            >> (P.x, P.y, a, C.a × a, C.r × a, C.g × a, C.b × a)
        else
            uInX = | T.D.x - T.A.x | ≥ | T.D.y - T.A.y |
            if { uInX if s.x ≥ s.y, ¬ uInX }
                p = (◐ T).D - (T.A ~ T.D)
                q = (◐ B).D - (B.A ~ B.D)
                M = ((L.A + R.A) / 2 + p, (L.B + R.B) / 2 + p + (q - p) / 3, (L.C + R.C) / 2 + p + (q - p) × 2 / 3, (L.D + R.D) / 2 + q) : Cubic
                << (◑ T, ◑ B, M, R, C00 ~ C10, C10, C01 ~ C11, C11, d + 1)
                << (◐ T, ◐ B, L, M, C00, C00 ~ C10, C01, C01 ~ C11, d + 1)
            else
                p = (◐ L).D - (L.A ~ L.D)
                q = (◐ R).D - (R.A ~ R.D)
                N = ((T.A + B.A) / 2 + p, (T.B + B.B) / 2 + p + (q - p) / 3, (T.C + B.C) / 2 + p + (q - p) × 2 / 3, (T.D + B.D) / 2 + q) : Cubic
                << (N, B, ◑ L, ◑ R, C00 ~ C01, C10 ~ C11, C01, C11, d + 1)
                << (T, N, ◐ L, ◐ R, C00, C10, C00 ~ C01, C10 ~ C11, d + 1)

PiecePixels : Piece >> PaintedPixel
    ∀ (x, y, a, ca, cr, cg, cb)
        if a > 0
            C = ((ca, cr, cg, cb) / a) : Color
            c = a ◁ 1
            >> ((C.a, C.a × C.r, C.a × C.g, C.a × C.b), (x, y, c, 1 - c))

MeshPixels : Patch >> PaintedPixel
    ⇒ SplitPatches → GroupBy (@y, @x) → ReduceBy (@y, @x; a ⊕ +, ca ⊕ +, cr ⊕ +, cg ⊕ +, cb ⊕ +) → PiecePixels

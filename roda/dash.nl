-- The pattern is on, off, on, off, repeating; phase is how far into it the path begins.
DashBeziers (on1, off1, on2, off2, phase : Real) : Bezier >> Bezier
    b1 = on1 ▷ 0
    b2 = b1 + (off1 ▷ 0)
    b3 = b2 + (on2 ▷ 0)
    b4 = b3 + (off2 ▷ 0)
    p = phase % b4
    ∀ (A, B, C)
        L = (‖B - A‖ + ‖C - B‖ + ‖C - A‖) / 2
        lit = p < b1 ∨ (b2 ≤ p ∧ p < b3)
        switch = { b1 if p < b1, b2 if p < b2, b3 if p < b3, b4 }
        r = switch - p
        if L ≤ r ∨ r ≤ 0
            if lit
                >> (A, B, C)
            p' = (p + L) % b4
        else
            t = r / L
            AB = A + (B - A) × t
            BC = B + (C - B) × t
            M = AB + (BC - AB) × t
            if lit
                >> (A, AB, M)
            p' = switch % b4
            << (M, BC, C)

DashedStroke (M : Matrix, w, l, c, on1, off1, on2, off2, phase : Real) : Cubic >> Bezier
    ⇒ TransformCubics (M) → FlattenCubics → DashBeziers (on1, off1, on2, off2, phase) → StrokePath (w, l, c)

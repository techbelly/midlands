-- One end of a bezier at (x, y): it arrives facing u (a is 1) or leaves facing v (d is 1).
End <: (x, y : Real, u, v : Vector, a, d : Real)

-- A turn about P at the stroke's edge, from facing u round to facing v; cap is 1 at a loose end.
Corner <: (P : Point, u, v : Vector, cap : Real)

BothWays : Bezier >> Bezier
    ∀ (A, B, C)
        >> (A, B, C)
        >> (C, B, A)

OffsetCurves (o : Real) : Bezier >> Bezier
    ∀ (A, B, C)
        u = A ⟂ B
        v = B ⟂ C
        M = (A ~ B) ~ (B ~ C)
        if u ∙ v ≥ 0.9
            w = (A ~ B) ⟂ (B ~ C)
            D = A + o × u
            F = C + o × v
            N = M + o × w
            E = 2 × N - (D ~ F)
            >> (D, E, F)
        else if A ≠# B ∧ B ≠# C
            << (M, B ~ C, C) << (A, A ~ B, M)

EndsOf : Bezier >> End
    ∀ (A, B, C)
        >> (C.x, C.y, B ⟂ C, (0, 0), 1, 0)
        >> (A.x, A.y, (0, 0), A ⟂ B, 0, 1)

CornersAt : End >> Corner
    ∀ (x, y, u, v, a, d)
        P = (x, y) : Point
        if a = 1 ∧ d = 1
            >> (P, u, v, 0)
            >> (P, -v, -u, 0)
        else if a = 1 ∧ d = 0
            >> (P, u, -u, 1)
        else if a = 0 ∧ d = 1
            >> (P, -v, v, 1)

-- A join is round where l < 0, else a miter within l; a cap is round where c < 0, else squared off c × o.
TurnCorners (o, l, c : Real) : Corner >> Bezier
    ∀ (P, u, v, cap)
        A = P + o × u
        C = P + o × v
        w = (A ⟂ C) ?* u
        if { c < 0 if cap, l < 0 }
            if u ∙ w ≥ 0.9
                N = P + o × w
                B = 2 × N - (A ~ C)
                >> (A, B, C)
            else
                << (P, w, v, cap) << (P, u, w, cap)
        else if cap
            t = (u.y, -u.x) : Vector
            E = A + o × c × t
            F = C + o × c × t
            >> (A, A ~ E, E) >> (E, E ~ F, F) >> (F, F ~ C, C)
        else if u ∙ w ≥ 1 / (l ▷ 1)
            p = o / (u ∙ w)
            M = P + p × w
            >> (M, M ~ C, C) >> (A, A ~ M, M)
        else
            >> (A, A ~ C, C)

StrokeSides (o : Real) : Bezier >> Bezier
    ⇒ BothWays → OffsetCurves (o)

StrokeCorners (o, l, c : Real) : Bezier >> Bezier
    ⇒ EndsOf → GroupBy (@y, @x) → ReduceBy (@y, @x; u ⊕ +, v ⊕ +, a ⊕ +, d ⊕ +) → CornersAt → TurnCorners (o, l, c)

-- The outline of a stroke w wide, to be filled by the non-zero rule; l and c as TurnCorners takes them.
StrokePath (w, l, c : Real) : Bezier >> Bezier
    ⇒ SanitizeBezierPath → DupCat (StrokeSides (w / 2), StrokeCorners (w / 2, l, c))

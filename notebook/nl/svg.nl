-- op: M 1, L 2, H 3, V 4, C 5, S 6, Z 7; rel: 1 for the lower-case form; unused numbers 0.
PathCommand <: (op, rel, a, b, c, d, e, f : Real)

-- A cubic, numbered by its subpath.
PathCubic <: (Z : Cubic, n : Real)

-- A straight segment as a cubic.
(A : Point) ↦ (B : Point) : Cubic
    (A, A + (B - A) / 3, A + (B - A) × 2 / 3, B)

PathCubics (closeAll : Real) : PathCommand >> PathCubic
    P = (0, 0) : Point
    S = (0, 0) : Point
    K = (0, 0) : Point
    n = 0
    open = 0
    curved = 0
    ∀ (op, rel, a, b, c, d, e, f)
        O = { P if rel, (0, 0) } : Point
        away = P.x ≠ S.x ∨ P.y ≠ S.y
        if op = 1
            if open ∧ closeAll ∧ away
                >> (P ↦ S, n)
            if open
                n' = n + 1
            P' = O + (a, b)
            S' = O + (a, b)
            open' = 0
        else if op = 7
            if open ∧ away
                >> (P ↦ S, n)
            n' = n + 1
            P' = S
            open' = 0
        else
            Q = { (O.x + a, P.y) if op = 3, (P.x, O.y + a) if op = 4, O + (a, b) } : Point
            if op = 5
                >> ((P, O + (a, b), O + (c, d), O + (e, f)), n)
                K' = O + (c, d)
                P' = O + (e, f)
            else if op = 6
                R = { P × 2 - K if curved, P } : Point
                >> ((P, R, O + (a, b), O + (c, d)), n)
                K' = O + (a, b)
                P' = O + (c, d)
            else
                >> (P ↦ Q, n)
                P' = Q
            open' = 1
        curved' = op = 5 ∨ op = 6
    if open ∧ closeAll ∧ (P.x ≠ S.x ∨ P.y ≠ S.y)
        >> (P ↦ S, n)

SvgFill (V, R : Matrix, min, max : Point) : Cubic >> CoverageSpan
    ⇒ FillPath (V ∘ R, min, max)

SvgFillBeziers (V, R : Matrix, min, max : Point) : Cubic >> Bezier
    ⇒ TransformCubics (V ∘ R) → FlattenCubics → ClipBeziers (min, max)

-- R is the SVG's own transform, V the view; the width scales as they scale lengths, never under minw.
SvgStroke (V, R : Matrix, w, minw, l, c : Real) : Cubic >> Bezier
    ⇒ StrokeOutline (V ∘ R, (w × √|∆(V ∘ R)|) ▷ minw, l, c)

-- A stroke, with no order. gezira's stroker walks a path twice, down one
-- side and back up the other, carrying the bezier before and the first of
-- all. Here a stroke is three things added up, and none of them needs the
-- beziers in order:
--
--   each bezier gives its two sides;
--   where one bezier arrives at the point another leaves, the two are
--   joined, on both sides;
--   an end that meets nothing is capped.
--
-- So a path that closes, one that does not, several in one stream, and the
-- pieces of a dashed line are all the same case. What says which ends
-- meet is the point itself: every bezier gives its two ends, and the ends
-- are added up point by point.
--
-- The limit: a point where more than one bezier arrives, or more than one
-- leaves (a path through one of its own corners), has no single pair to
-- join, and is left with no join at all.
--
-- The arithmetic of the sides, the joins and the caps is gezira's, line
-- for line, with `<<` where gezira has a process become two.

-- One end of a bezier, at (x, y): `u` is the way it faces as it arrives
-- there and `a` is 1, or `v` is the way it faces as it leaves and `d` is 1.
-- Added up at a point, they say how many arrive and leave, and facing where.
End <: (x, y : Real, u, v : Vector, a, d : Real)

-- A turn about P at the stroke's edge, from facing u round to facing v.
-- `cap` is 1 for the turn right round at a loose end.
Corner <: (P : Point, u, v : Vector, cap : Real)

BothWays : Bezier >> Bezier
    ∀ (A, B, C)
        >> (A, B, C)
        >> (C, B, A)

-- A bezier moved o to its side (gezira's OffsetBezier).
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

-- What is to be done at a point, from the ends added up there: a join on
-- each side where one arrives and one leaves, a cap where there is only
-- the one.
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

-- A corner drawn (gezira's RoundJoin, MiterJoin and CapBezier). A round
-- one, a join where l < 0 or a cap where c < 0, is an arc, cut in two
-- until each part turns little enough to be one bezier. A join is
-- otherwise brought to a point if that is within l of the path, and cut
-- straight across if not; a cap is otherwise squared off, c × o beyond the
-- end.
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

-- The outline of a stroke w wide, to be filled by the non-zero rule: as
-- gezira's StrokeBezierPath, the same beziers in another order.
StrokePath (w, l, c : Real) : Bezier >> Bezier
    ⇒ SanitizeBezierPath → DupCat (StrokeSides (w / 2), StrokeCorners (w / 2, l, c))

-- The stroker roda had for the pieces of a dashed line, before a stroke was
-- said with no order (roda/stroke.nl). It is gezira's with one change: a
-- bezier that does not begin where the last one ended starts a new piece,
-- the last piece is capped, and the new bezier is the first of its piece.
-- It is kept for two things. It turns into another process in the middle
-- of a stream, under a condition, which the tests of that ask of it. And
-- roda's stroke is held to it for pieces that do not close. (A piece that
-- closes, with others beside it, it joins on one side and caps on the
-- other: only the last piece of each pass is asked whether it closes.)
OffsetAndJoinPieces (o, l, c : Real, Z1, Zi : Bezier) : Bezier >> Bezier
    ∀ Zj
        if Zi.C =# Zj.A
            ⇒ OffsetAndJoinPieces (o, l, c, Z1, Zj) → JoinBeziers (o, l, Zi, Zj) → OffsetBezier (o, Zi)
        else
            ⇒ OffsetAndJoinPieces (o, l, c, Zj, Zj) → CapBezier (o, c, Zi) → OffsetBezier (o, Zi)
    if Zi.C =# Z1.A
        ⇒ JoinBeziers (o, l, Zi, Z1) → OffsetBezier (o, Zi)
    else
        ⇒ CapBezier (o, c, Zi) → OffsetBezier (o, Zi)

StrokePiecesOneSide (w, l, c : Real) : Bezier >> Bezier
    ∀ Z1
        ⇒ OffsetAndJoinPieces ((w / 2), l, c, Z1, Z1) → (→)

StrokePieces (w, l, c : Real) : Bezier >> Bezier
    ⇒ SanitizeBezierPath →
      DupCat (StrokePiecesOneSide (w, l, c),
              Reverse → ReverseBeziers → StrokePiecesOneSide (w, l, c))

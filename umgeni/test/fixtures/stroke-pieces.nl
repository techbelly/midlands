-- The stroker roda had for the pieces of a dashed line, which roda/stroke.nl is held to.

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

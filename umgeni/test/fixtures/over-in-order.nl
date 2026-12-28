-- Laying one colour over another the plain way, which roda/over.nl is held to.

OverInOrder : Pixel >> Pixel
    x = 0
    y = 0
    S = 0 : Color
    ∀ (x', y', C)
        if x' = x ∧ y' = y
            S' = C + S × (1 - C.a)
        else
            if S.a ≠ 0
                >> (x, y, S)
            S' = C
    if S.a ≠ 0
        >> (x, y, S)

MixPixels : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → OverInOrder

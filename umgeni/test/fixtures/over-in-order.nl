-- One colour laid over another, the plain way: the pieces at each pixel
-- brought together in the order they came, and each laid over what is
-- there, which is gezira's CompositeOver, A + B × (1 - A.a). roda/over.nl
-- says the same picture as a sum, and is held to this. A pixel with
-- nothing in it is not said.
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

-- A picture from its painted pixels. Every painting ends in PaintedPixels:
-- a colour, a pixel, and how much of the pixel is covered. A pixel that
-- several shapes touch has several, and what it shows is each of them over
-- those before it, which is gezira's CompositeOver, A + B × (1 - A.a).
--
-- A pixel partly covered is a pixel covered by a paler colour: Covered says
-- so, and after it a piece of a pixel and a finished pixel are the same
-- thing. MixPixels brings the pieces at each pixel together in the order
-- they came, which is the order the shapes were painted in, and OverInOrder
-- lays each over what is there. A pixel with nothing in it is not said.
Pixel <: (x, y : Real, C : Color)

Covered : PaintedPixel >> Pixel
    ∀ (C, P)
        >> (P.x, P.y, C × P.c)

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

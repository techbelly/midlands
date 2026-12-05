-- A picture from its painted pixels. Every painting ends in PaintedPixels:
-- a colour, a pixel, and how much of the pixel is covered. A pixel that
-- several shapes touch has several, and what it shows is each of them over
-- those painted before it: gezira's CompositeOver, A + B × (1 - A.a).
--
-- A pixel partly covered is a pixel covered by a paler colour: Covered says
-- so, and after it a piece of a pixel and a finished pixel are the same
-- thing.
--
-- Laying one over another is said here as a sum. Take the pieces front
-- first: the shape painted last, then the one before it. What a piece adds
-- to its pixel is its colour, times however much all those in front of it
-- let through: T, the product so far of their (1 - alpha) at that pixel.
-- Then the pieces at a pixel are added up, and every pixel a piece was at
-- is said. Nothing here waits for the last piece before it takes the
-- first, so a picture can be given a shape at a time.
Pixel <: (x, y : Real, C : Color)

Covered : PaintedPixel >> Pixel
    ∀ (C, P)
        >> (P.x, P.y, C × P.c)

Showing : Pixel >> Pixel
    ∀ (x, y, C) with T = ×[ 1 - C.a ] by (@y, @x)
        >> (x, y, C × T)

MixFrontFirst : Pixel >> Pixel
    ⇒ GroupBy stable (@y, @x) → Showing → ReduceBy (@y, @x; C ⊕ +)

-- From painted pixels, front first, to the picture.
MixPainted : PaintedPixel >> Pixel
    ⇒ Covered → MixFrontFirst

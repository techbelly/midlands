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

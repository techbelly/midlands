# roda

The Nile written beyond gezira: what a 2D graphics library needs that
Amelang's 600 lines did not cover, in about 450 more. Gezira is the island
in the Nile at Cairo; Roda is the island beside it.

Each file is one idea, and each is plain Nile apart from the declared access
patterns umgeni adds (`GroupBy`, `ReduceBy`, running sums `with H = +[…]`,
adjacent pairs `p ∷ q`), which are what let a pipeline lower to the GPU.

| file | what it adds | lines |
|---|---|---|
| [vector.nl](vector.nl) | cubic Béziers (gezira's are quadratic): flattening, transforms; affine maps composed (`∘`), inverted (`⁻¹`), and `Compose`, which folds a list of maps for a host; fill and stroke pipelines from cubics | 48 |
| [rasterize-parallel.nl](rasterize-parallel.nl) | a rasterizer said once, `RasterizeBy`: curves cut into edge samples, the samples summed by pixel in any order (`GroupBy → ReduceBy`), the sums run along each row, the winding turned into coverage. The cutting and the fill rule are its two parameters; gezira's cutting with the non-zero rule is `RasterizeParallel`, which the GPU lowers | 27 |
| [rasterize-exact.nl](rasterize-exact.nl) | a rasterizer exact for the curve it is given: a quadratic cut where it turns and where it meets the pixel grid, each piece saying the area under the curve itself. gezira's moves a split point onto the grid when it is within a tenth of a pixel, and takes a piece as its chord; this one's coverage follows its control points smoothly, so its derivative is the area's, and the CPU and the GPU agree on it | 54 |
| [spans.nl](spans.nl) | coverage spans painted in one colour, as pixels for a host to write | 10 |
| [over.nl](over.nl) | a picture from its painted pixels, each laid over those painted before it at its pixel (gezira's `CompositeOver`, which a host's loop did until now), said as a sum: a pixel partly covered is taken as a paler colour; then, front first, each piece is weighted by the running product of what those in front of it let through, and the pieces are added up. umgeni writes it as a loop over a table of pixels, which takes a picture a shape at a time | 16 |
| [evenodd.nl](evenodd.nl) | the even-odd fill rule: one operator folding the winding into a triangle wave | 16 |
| [stroke.nl](stroke.nl) | a stroke with no order: each bezier's two sides, a join where one bezier arrives at the point another leaves, a cap at an end that meets nothing, the ends brought together by adding them up point by point. The arithmetic is gezira's and so are the beziers, to the last bit, in another order; a closed path, an open one, several paths in a stream and the pieces of a dashed line are one case. It falls short where a path passes through one of its own corners. The sides and the corners lower to the GPU; the whole does not yet (the `DupCat` that adds them) | 76 |
| [dash.nl](dash.nl) | dash patterns of up to four lengths: a path cut into its dashes, which the stroke in stroke.nl outlines, each with its own caps | 28 |
| [clip.nl](clip.nl) | clipping to any shape, as a join of two pixel streams by pixel, reduced by `+` alone (the product of two coverages from their sum and sum of squares); masking by a texture's alpha | 26 |
| [image.nl](image.nl) | painting with an image, once or repeated, through `ReadImage`, a process the host supplies by signature (Nile has no memory to read) | 8 |
| [filter.nl](filter.nl) | gezira's filters as stages: a pixel asks for the colour at a point, a filter turns one ask into several with weights (`AskBilinear`, `AskBlur5`), and the answers are added up once, by pixel (`Answer`). gezira's filter wraps a texture, sends it points and counts the colours back in fours or fives; here a blur of a blur of a filter is three stages in a row, the pixels may come in any order, and the whole lowers to the GPU. The colours are gezira's to the last bit for one filter; where gezira holds each filter's sum between 0 and 1, this holds none, so the bicubic, whose weights go below nothing, is not here, nor the wider blurs | 52 |
| [patch.nl](patch.nl) | mesh gradients: a Coons patch cut in two until a piece lies within a pixel, the pieces summed per pixel. Exact, and slow | 46 |
| [text.nl](text.nl) | text layout: word widths by a backwards running sum, greedy line breaking, placement and clipping of the glyph outlines | 45 |

The demos' manifests (`notebook/nl/*.nl-lib`) list these with gezira's files;
what a page needs beyond them (SVG path commands, Cairo's sample gradients)
stays in `notebook/nl`. The sizes are from `npm run sizes`.

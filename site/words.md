# The site's words

Every word a reader sees on the new site, in one file, for you to rewrite.
Edit it however you like and tell me when you are done; I will put it back
into the pages and the figures. Nothing reads this file: the pages stay as
they are until then.

How it is laid out, so that I can find my way back:

- Each page starts at a line `# PAGE: name.html`. Keep those lines.
- `## Title`, `## Lede` and `## Heading: …` mark what the text under them
  is. Change the words after `Heading:` freely. Add, remove or reorder
  headings, paragraphs and list items as you please.
- A line in square brackets, such as `[FIGURE: Coverage …]`, marks where
  something that is not prose sits. Move it if you want it elsewhere.
- Links are `[the words](where)`, code is in `backticks`, `**bold**` and
  `*italic*` are as usual. Leave a link's `(where)` alone unless you mean to
  point somewhere else.
- Where a sentence has a `{…}` in it, that is a number or a name the page
  fills in as it runs. Keep the braces and move them where the sentence
  needs them.
- If you want something I have not allowed for (a new page, a picture, a
  different order of pages), write a note to me in the file on a line that
  starts `NOTE:`.

The older pages under "notebook" are not here; they stay as they were.

Some figures that are quoted in the text, so that you can keep them true:
gezira is 593 lines of Nile and roda 449; the rasterizer shown is 40 lines;
what Nile means is 586 lines of equations, of which nile.mooi is 196; the
compiler is about 13,200 lines of Elm and Mooi about 1,950; the tiger has
240 paths and is drawn by about 310 lines of Nile.

---

# PAGE: index.html

Browser tab: midlands: an experiment in compilation and concision

Description (for search engines and link previews): A 2D graphics library in about a thousand lines of Nile, a compiler that reads what Nile means from equations, and what follows when a program says only what its problem is.

## Title

A complete rasterizer in 40 lines of code, sort of.

## Lede

A rasterizer turns a curve into pixels with smooth edges. You can see the code for this one over on the right. It’s running on this page. It’s written in a language called Nile. It’s one of the most important parts of a graphics library.

[FIGURE: Coverage — its own words are under "Words inside the figures" below]

## Heading: Where did the rest go?

Cairo, the library which draws the text and shapes on a great many of our screens, is about a hundred thousand lines of C. The maths of rendering would fit on one page. Good luck finding it in all the programming.

Some fifteen years ago Dan Amelang made a language that was suited to expressing that kind of math, Nile. In Nile a program is a few small typed processes acting on numbers. He wrote a graphics library in it called gezira: curves, strokes, a rasterizer, gradients, compositing, filters. It came to about six hundred lines. It was part of STEPS, a project of Alan Kay's group to write a whole personal computing system in twenty thousand.

The mind-blowing thing for me is not that the Gezira library is compact. It’s that everything in it is about rendering and almost nothing in there is there for the machine’s sake. The forty lines above are the formula for the area under a curve, cut up by pixel and added up along each row, and that is how they read.

## Heading: What midlands is

midlands picks that work up, a decade on, to see how far it goes.

- **gezira**, as Amelang wrote it, and **roda**: another four hundred and fifty lines of Nile for what gezira left out. Cubic curves, text layout, dashes, clipping, a second fill rule, a rasterizer a graphics card can run. Together, about a thousand lines.
- **mooi**, a second small language, for writing the semantics of a language like Nile. Nile's meaning is expressed in six hundred lines of equations from which we can build an interpreter or emit an intermediate form ready for compilation.
- **umgeni**, a Nile parser and a compiler that uses mooi to understand Nile. From one source it writes JavaScript, WebAssembly and shaders for the GPU, and it is small enough to run in a web page, which is where these pages compile theirs.

[PICTURE: the tiger]
Alt text: The Ghostscript tiger: an orange and black tiger's head, drawn in flat colours.
Caption: The Ghostscript tiger. All 240 of its paths are filled and stroked by about 300 lines of Nile. [You can play with it in the notebook](notebook/tiger.html), on the CPU or the GPU.

## Heading: Two things I didn't expect

The Nile only describes the rendering. It doesn't tell the machine how to do it, so the compiler has a lot of freedom. A couple of things came out of that.

The first is derivatives. You can ask the rasterizer how its picture would change if you moved one of the curve's points. The compiler works that out by applying the ordinary rules of calculus to every operation in the program, so I didn't have to write a second rasterizer. In the notebook there's a shape that uses this to turn itself into a letter, and some small text that uses it to line itself up with the pixel grid.

The second is the GPU. If the Nile says that some sums can be done in any order, the same program will run on a graphics card with a thread for each curve. There's still only one rasterizer to maintain.

This is what I like most about keeping things small. Once you can see everything you've got, you can start trying things with it.

## Heading: Five short demos

1. [A rasterizer in 40 lines of Nile](coverage.html) — One curve, and the code that fills it in.
2. [What flows between the stages](streams.html) — Stop the pipeline after any stage and look at what's coming out.
3. [One meaning, four readings](meaning.html) — Four equations that work as an interpreter, a compiler or a derivative, depending on what you plug into them.
4. [One program, four machines](machines.html) — The same Nile as JavaScript, as WebAssembly and on the GPU. You can read the code it generates.
5. [The rasterizer's derivative](derivative.html) — How the picture changes when a point moves, and a curve that uses that to find a shape.

The [notebook](notebook/index.html) has the bigger demos, with longer write-ups: text set from real fonts, the Ghostscript tiger, strokes, Cairo's own sample pictures redrawn, a paint editor, and two experiments with derivatives.

## Heading: What it isn't

It isn't fast. A hand-tuned engine like Skia will be many times quicker, and it does a lot more. It isn't finished either, and it's just me working on it. I don't know how far this approach will go. It does work though, and I think it shows that a lot of the software we all depend on could be small enough for one person to read.

## Heading: Want to have a look?

The best place to start is [the rasterizer](gezira/rasterize.nl). After that there are [the equations for what Nile means](meaning/nile.mooi), and then [the compiler](https://github.com/techbelly/midlands), which has a README that walks you through it. If you spot something that's wrong, or it reminds you of something else, or you can think of another problem that might suit this approach, I'd really like to hear about it.

(small print) Ben Griffiths

# PAGE: coverage.html

Browser tab: Coverage · midlands

## Title

A rasterizer in 40 lines of Nile

## Lede

The code on the right turns a curve into pixels with smooth edges. Dan Amelang wrote it, and it's running on this page. Try dragging A, B or C.

[FIGURE: Coverage — its own words are under "Words inside the figures" below]

## Heading: What to notice

- Each pixel is as dark as the fraction of it that the shape covers. There's no sampling and no blurring. The darkness is an area, calculated from the curve.
- The program is two processes with a sort in between. `DecomposeBeziers` keeps cutting a curve in half until each piece fits inside one pixel. For each piece it outputs two numbers: how much of its pixel is to the right of the piece, and how tall the piece is. The height matters because that's how much the piece covers of every pixel further along the row.
- `CombineEdgeSamples` then goes along each row adding those numbers up, and that gives the coverage of each pixel.
- The two numbers under the picture are close but not the same. Gezira moves a cut onto the pixel grid if it lands within a tenth of a pixel of it, and it treats each small piece as a straight line. So the area it gets is slightly off from the curve's real area.

## Heading: How it runs here

When the page loaded it fetched [rasterize.nl](gezira/rasterize.nl) as text. The compiler is part of the page, and it turned the Nile into its intermediate form. Every time you move the curve, the page runs that form one step at a time on two Béziers (the curve, and the straight line back to where it started) and draws the spans that come out as squares. This is the slow way to run it. [A later page](machines.html) compiles it properly.

(next link) Next: [what flows between the stages](streams.html).

# PAGE: streams.html

Browser tab: Streams · midlands

## Title

What flows between the stages

## Lede

A Nile program is a few small processes joined together with arrows. Each one takes in a stream of tokens and puts out another stream, so you can stop after any of them and look at what's there. Pick a stage to see what comes out of it.

[FIGURE: Streams — its own words are under "Words inside the figures" below]

## Heading: What to notice

- This is the rasterizer from [the previous page](coverage.html). The whole pipeline is one line of Nile:
  `⇒ DecomposeBeziers → SortBy (@x) → SortBy (@y) → CombineEdgeSamples`
- A token is just a few numbers. A stage doesn't know what comes before it or after it. That's why you can join stages up in any order where the types fit, and why the compiler gets to decide how to actually run them.
- `DecomposeBeziers` outputs its pieces in the order they come along the curve, which isn't much use for drawing rows of pixels. It doesn't need to care about that. The sort puts them into rows, and the last stage only needs them to be in rows.

(next link) Next: [how the compiler knows what Nile means](meaning.html).

# PAGE: meaning.html

Browser tab: Meaning · midlands

## Title

One meaning, four readings

## Lede

The first four equations here describe what a sum of products means. They don't say what a number is, or what adding does. You get different results depending on how you fill those in.

[FIGURE: Meaning — its own words are under "Words inside the figures" below]

## Heading: What to notice

- The equations are the program. Try changing one, like the rule for `mul` under `slopes`, and the answers update as you type.
- `eval` is only written once. The interpreter, the compiler, the derivative and the simplifier are each a few lines next to it, and none of them has to walk the tree again.
- The language the equations are written in is called mooi. There isn't much to it: equations, and patterns that look like the tree they match.

## Heading: How midlands uses this

This is how the compiler is built. [What a Nile kernel means](meaning/nile.mooi) is about 200 lines of equations like these. If you run them with numbers you get an interpreter, and the tests use that to decide what the right answer is. If you run them with symbols instead, what comes out is the compiler's intermediate form. And if you run them with pairs (a value and its slopes) you get [the derivative of a rasterizer](derivative.html), without anyone having to write one.

(next link) Next: [the same Nile on four machines](machines.html).

# PAGE: machines.html

Browser tab: Machines · midlands

## Title

One program, four machines

## Lede

When this page loaded it compiled the rasterizer four ways: as an intermediate form that gets run one step at a time, as JavaScript, as WebAssembly, and as shaders for the graphics card. Pick a machine to see the code it was given. If you drag the curve, all four redraw it.

[FIGURE: Machines — its own words are under "Words inside the figures" below]

## Heading: What to notice

- Nile doesn't mention loops, memory or threads, so the compiler gets to choose. In JavaScript, a stage that feeds tokens back to itself becomes a loop over a list of waiting tokens. On the graphics card each curve gets its own thread, and all the threads add into a grid at the same time.
- There's a catch. This isn't quite [the rasterizer from the first page](coverage.html). That one has a sort in it, and a sort needs the whole stream in order, which doesn't work across lots of threads. This version swaps the sort for a line that says the order doesn't matter: `GroupBy (@y, @x) → ReduceBy (@y, @x; a ⊕ +, h ⊕ +)`. A sum can be done in any order, so every thread can add at once.
- The generated JavaScript is meant to be readable. Each stage is a function, and where the Nile has `>>` it calls the next one.
- The compiler that did all this is running in the page. It's written in Elm, and it gets the meaning of Nile from [equations](meaning.html).

(small print) The timings are for one small curve, which isn't enough work to tell you how fast each machine really is. The [tiger](notebook/tiger.html) in the notebook is a better test.

(next link) Next: [the rasterizer's derivative](derivative.html).

# PAGE: derivative.html

Browser tab: Derivative · midlands

## Title

The rasterizer's derivative

## Lede

On this page the rasterizer has been compiled as its own derivative. For each pixel you get its coverage, and also how that coverage would change if one of the curve's points moved. Pick a point and a direction, and try dragging the curve.

[FIGURE: Derivative — its own words are under "Words inside the figures" below]

## Heading: What to notice

- One colour shows the pixels that would gain coverage and the other shows the pixels that would lose it. Only the edge is coloured, because moving a point doesn't change the pixels in the middle. They're already full.
- I didn't differentiate the rasterizer by hand. The compiler knows the rule for a sum and the rule for a product (see [the meaning page](meaning.html)) and applies them to every operation in the program. The Nile itself isn't changed.
- If you add up the slopes of all the pixels, you get how fast the total area is changing, and you can check that against the formula for the curve's area. With roda's exact rasterizer the two numbers match. With gezira's they don't. Gezira nudges its cuts onto the pixel grid, so its picture changes in small jumps, and the slope you measure inside a jump isn't the slope of the overall trend. I only found that out by taking the derivative.
- Once you have a slope you can follow it. *Find the grey shape* moves the three points a little at a time, in whichever direction makes the picture more like the grey one. It's worth trying with both rasterizers.

## Heading: More like this

The notebook has bigger versions of this: [a circle with 32 points that turns itself into a letter](notebook/derivative.html), and [a paragraph of small text that lines itself up with the pixel grid](notebook/hinting.html). In the second one the stems of the letters end up on pixel boundaries, even though nothing in the code knows what a stem is.

(next link) Back to [the start](index.html).

---

# Words inside the figures

These are short, and sit in the interactive part of each page.

## Figure: Coverage (on index.html and coverage.html)

Caption under the picture:
Two Béziers go in and {how many} spans come out. The spans cover **{area}** pixels. The formula for the curve's area gives **{area}**.

## Figure: Streams (streams.html)

The buttons are the Nile's own names and stay as they are: Bezier, DecomposeBeziers, SortBy (@x), SortBy (@y), CombineEdgeSamples. Under the picture, for each:

- Bezier: The input: two Béziers, one for the curve and one for the straight line back. Each is six numbers.
- DecomposeBeziers: Each curve gets cut in half, and in half again, until every piece fits inside one pixel. For each piece you get where it is, how much of its pixel is to its right (a), and how tall it is (h). They come out in order along the curve and then along the line back. The thin line shows the order.
- SortBy (@x): The same samples, sorted by x. They're now in columns.
- SortBy (@y): Now sorted by y as well. The sort is stable, so samples that were already in x order stay that way. That gives rows, each one going left to right.
- CombineEdgeSamples: This goes along each row adding up. It outputs spans: a pixel, how covered it is (c), and how many pixels in a row have that same coverage (l).

Under the table of numbers:
{how many} tokens. The first 14 are shown.

## Figure: Meaning (meaning.html)

Label over the box you type in: A sum
Label over the slider: x = {value}

The four answers, each a label and then the answer:
- with **numbers**: the value
- with **text**: a program
- with **slopes**: how fast it's changing as x changes
- with **trees**: a simpler sum

When the sum cannot be read:
- I wasn't expecting `{character}` there. You can use numbers, x, +, * and brackets.
- There's a bracket that isn't closed.
- You can use numbers, x, +, * and brackets.

The equations on that page are the file mooi/examples/arithmetic.mooi, comments and all. They are also a test and an example in the mooi guide, so edit their comments in that file, not here.

## Figure: Machines (machines.html)

The four buttons (each is followed by its time, such as "· 0.11 ms"):
- Step by step
- JavaScript
- WebAssembly
- GPU (WGSL)

Caption under the picture:
All four machines have drawn this curve. The biggest difference between them in any pixel is **{difference}** (where 1 is a fully covered pixel).

While waiting: Drawing…

When a machine cannot run it: This machine can't run it: {why}.

Over the WebAssembly bytes: A WebAssembly module, {how many} bytes. These are the first 448:

## Figure: Derivative (derivative.html)

Buttons: roda's exact rasterizer · gezira's rasterizer · A → · A ↓ · B → · B ↓ · C → · C ↓

Beside the picture:
- If {B →} moves by a pixel, the covered area changes by **{number}** pixels. (This is the slopes of all the pixels added up.)
- The formula for the curve's area gives **{number}**
- With a slope for each coordinate, the curve can move itself towards the grey shape.

The button: Find the grey shape (and, while it is going: Stop)

---

# On every page

The line across the top: midlands · coverage · streams · meaning · machines · derivative · notebook · source

(The five page names are also the files' names. Say if you want them called something else and I will rename both.)

The foot:
midlands is by Ben Griffiths and is MIT licensed. Nile and gezira are by Dan Amelang, and came out of the [STEPS](https://tinlizzie.org/VPRIPapers/) project at Viewpoints Research Institute.

If a figure fails to start: This figure couldn't start: {why}

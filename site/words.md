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

Browser tab: midlands: a graphics library you can read

Description (for search engines and link previews): A 2D graphics library in about a thousand lines of Nile, a compiler that reads what Nile means from equations, and what follows when a program says only what its problem is.

## Title

A graphics library you can read in an afternoon

## Lede

Here is a rasterizer. It turns a curve into pixels with smooth edges, it is forty lines long, and it is running on this page. Drag a point.

[FIGURE: Coverage — its own words are under "Words inside the figures" below]

## Heading: Where did the rest go?

Cairo, which draws the text and shapes on a great many screens, is about a hundred thousand lines of C. The mathematics in it would fit in a chapter. So what is the rest?

Some fifteen years ago Dan Amelang tried writing only the chapter. He made a language for it, Nile, in which a program is a few small processes passing a stream of numbers along, and wrote a graphics library in it called gezira: curves, strokes, a rasterizer, gradients, compositing, filters. It came to about six hundred lines. It was part of STEPS, a project of Alan Kay's group to write a whole personal computing system in twenty thousand.

What I cannot get over is not that the program is short. It is that it looks like the problem. The forty lines above are the formula for the area under a curve, cut up by pixel and added up along each row, and that is how they read. Almost nothing in them is there for the machine's sake.

## Heading: What midlands is

midlands picks that work up, a decade on, to see how far it goes.

- **gezira**, as Amelang wrote it, and **roda**: another four hundred and fifty lines of Nile for what gezira left out. Cubic curves, text layout, dashes, clipping, a second fill rule, a rasterizer a graphics card can run. Together, about a thousand lines.
- **umgeni**, a compiler for Nile that tries to be as readable as the Nile. From one source it writes JavaScript, WebAssembly and shaders for the GPU, and it is small enough to run in a web page, which is where these pages compile theirs.
- **Mooi**, a second small language, for writing down what the first one means. Nile's meaning is six hundred lines of equations. The compiler reads them, and so does the interpreter it is tested against. They are the same equations.

[PICTURE: the tiger]
Alt text: The Ghostscript tiger: an orange and black tiger's head, drawn in flat colours.
Caption: The Ghostscript tiger, every one of its 240 paths filled and stroked by about three hundred lines of Nile. [It is live in the notebook](notebook/tiger.html), on the CPU or the GPU.

## Heading: What you get for it

A program that says only what its problem is can be asked other questions.

Ask the rasterizer how its picture would change if a point moved, and it can tell you, because the compiler can take the derivative of every line of it. Nobody wrote the derivative. With it a shape can find a letter, and small text can find the pixel grid. Say in the Nile that some sums may be done in any order, and the same program runs on a graphics card, a thread to each curve. Nobody wrote it a second time for the card.

That is the part I would like to persuade you of. Small is pleasant, but the point of small is that you can see what you have, and then it starts giving you things.

## Heading: Five short demos

1. [A rasterizer you can read](coverage.html) — One curve, and the forty lines that fill it.
2. [What flows between the stages](streams.html) — Stop the pipeline anywhere and look.
3. [One meaning, four readings](meaning.html) — Equations that are an interpreter, a compiler and a derivative, depending on who reads them.
4. [One program, four machines](machines.html) — The same Nile as JavaScript, as WebAssembly and on the GPU, with the code to read.
5. [What nobody wrote](derivative.html) — The rasterizer's derivative, and a curve that follows it home.

The [notebook](notebook/index.html) has the larger pieces, with more words: text set from real fonts, the Ghostscript tiger, strokes, Cairo's own samples redrawn, a paint editor, and the two experiments with derivatives.

## Heading: What it is not

It is not fast: a hand-tuned engine is many times quicker and does far more. It is not finished, and it is one person's project. It is an argument, with working parts, that the software under our feet could be small enough for a person to read, and that getting it small is mostly a matter of finding the language in which the problem says itself.

## Heading: If this interests you

Read [the rasterizer](gezira/rasterize.nl), then [what Nile means](meaning/nile.mooi), then [the compiler](https://github.com/techbelly/midlands), which has a map at its front door. Then tell me where it is wrong, what it reminds you of, and what else you think might have this shape. I would like to know.

(small print) Ben Griffiths

# PAGE: coverage.html

Browser tab: Coverage · midlands

## Title

A rasterizer you can read

## Lede

The forty lines beside the picture turn a curve into pixels, with smooth edges. They are Dan Amelang's, and they are running on this page. Drag A, B or C.

[FIGURE: Coverage — its own words are under "Words inside the figures" below]

## Heading: What to notice

- A pixel is as dark as the share of it the shape covers. Nothing is sampled and nothing is blurred: the darkness is an area, worked out from the curve.
- The program is two processes with a sort between them. `DecomposeBeziers` cuts a curve in half until each piece lies inside one pixel. Each piece then says two things: how much of its own pixel lies to its right, and how tall it is, which is how much it covers of every pixel further along the row.
- `CombineEdgeSamples` adds up what the pieces said, along each row. That is the whole of it.
- The two figures under the picture nearly agree. Gezira moves a cut onto the pixel grid when it falls within a tenth of a pixel of it, and treats each small piece as a straight line, so its area is close to the curve's and not equal to it.

## Heading: How it runs here

The page fetched [rasterize.nl](gezira/rasterize.nl) as text when it opened, and the compiler, which is in the page, took it as far as its own plain form of the program. Each time the curve moves that is run, a step at a time, on two Béziers (the curve, and the straight line back to its start), and the spans it gives back are drawn as squares. A [later page](machines.html) compiles it the rest of the way.

(next link) Next: [what flows between the stages](streams.html).

# PAGE: streams.html

Browser tab: Streams · midlands

## Title

What flows between the stages

## Lede

A Nile program is small processes joined by arrows. Each takes a stream of tokens and gives a stream of tokens, so you can stop between any two and look. Choose a stage to see what comes out of it.

[FIGURE: Streams — its own words are under "Words inside the figures" below]

## Heading: What to notice

- This is the rasterizer from [the page before](coverage.html), one line of Nile:
  `⇒ DecomposeBeziers → SortBy (@x) → SortBy (@y) → CombineEdgeSamples`
- A token is a few numbers and nothing else. No stage knows what is before it or after it, which is why they can be joined in any order that fits, and why a compiler is free to decide how they are run.
- The cutting says its pieces in the order of the curve, which is no use to a screen. It does not have to care. Putting them in rows is the sort's job, and the adding up needs only the rows.

(next link) Next: [how the compiler knows what Nile means](meaning.html).

# PAGE: meaning.html

Browser tab: Meaning · midlands

## Title

One meaning, four readings

## Lede

The first four equations here say what a sum of products means. They leave out what a number is and what adding does. Whoever fills that in decides what comes out.

[FIGURE: Meaning — its own words are under "Words inside the figures" below]

## Heading: What to notice

- The equations are the program. Change one, say the rule for `mul` under `slopes`, and the answers change as you type.
- `eval` is written once. An interpreter, a compiler, a derivative and a simplifier are each a handful of lines beside it, and none of them walks the tree again.
- The language the equations are in is Mooi. It has equations, patterns shaped like the tree they match, and little else.

## Heading: Why it matters here

The compiler is built this way. [What a Nile kernel means](meaning/nile.mooi) is about two hundred lines of such equations. Read with numbers they are an interpreter, which the tests use to say what the right answer is. Read with symbols, what they leave behind is the compiler's intermediate code: the same equations are its front end. Read with pairs, a value and its slopes, they give [a rasterizer's derivative](derivative.html), which nobody wrote.

(next link) Next: [the same Nile on three machines](machines.html).

# PAGE: machines.html

Browser tab: Machines · midlands

## Title

One program, four machines

## Lede

The rasterizer was compiled four ways when this page opened: left as it is and run step by step, to JavaScript, to WebAssembly, and to shaders for the graphics card. Choose a machine to see what it was given to run. Drag the curve and all four draw it.

[FIGURE: Machines — its own words are under "Words inside the figures" below]

## Heading: What to notice

- The Nile says nothing about loops, memory or threads, so the compiler is free to choose. In JavaScript a stage that feeds itself is a loop over a list of waiting tokens. On the graphics card every curve has a thread of its own, and the adding up is done by all of them at once into a grid.
- That freedom has to be earned. This is not quite [the rasterizer from the first page](coverage.html): its sort has been replaced by a line that says the order does not matter, `GroupBy (@y, @x) → ReduceBy (@y, @x; a ⊕ +, h ⊕ +)`. A sort wants the whole stream in order. A sum does not care, so every thread can add at once.
- The generated JavaScript is meant to be read. Each stage is a function, and where the Nile says `>>` it calls the next.
- The compiler that did this is in the page. It is written in Elm, and it reads what Nile means from [equations](meaning.html).

(small print) The times are for one small curve, which is too little work to say how fast a machine is. The [tiger](notebook/tiger.html) in the notebook is a fairer test.

(next link) Next: [what the form gives that nobody wrote](derivative.html).

# PAGE: derivative.html

Browser tab: Derivative · midlands

## Title

What nobody wrote

## Lede

Here the rasterizer has been compiled as its own derivative. Every pixel comes back with its cover and with how that cover would change if a point of the curve moved. Choose a point and a direction; drag the curve.

[FIGURE: Derivative — its own words are under "Words inside the figures" below]

## Heading: What to notice

- One colour marks the pixels that would gain cover, the other those that would lose it. Only the edge is coloured: move a point and the middle stays as full as it was.
- Nobody differentiated the rasterizer. The compiler knows the rule for a sum and the rule for a product, as on [the meaning page](meaning.html), and applies them to every line of the Nile. The Nile is not touched.
- Added up over the picture, the pixels' slopes say how the area changes, and that can be checked against the curve's formula. With roda's exact rasterizer the two agree. Choose gezira's and they do not: it nudges its cuts onto the pixel grid, so its picture changes in small steps and the slope of a step is not the slope of the hill. Nothing showed that until its derivative was taken.
- A slope is something to follow. *Find the grey shape* moves the three points, a little at a time, towards whatever makes this picture more like that one. Try it with each rasterizer.

## Heading: Further

The notebook has this at full size: [a circle of thirty-two points finds a letter](notebook/derivative.html), and [a paragraph of small text finds the pixel grid](notebook/hinting.html), its stems coming to rest on pixel lines without anything saying what a stem is.

(next link) Back to [the beginning](index.html).

---

# Words inside the figures

These are short, and sit in the interactive part of each page.

## Figure: Coverage (on index.html and coverage.html)

Caption under the picture:
Two Béziers go in and {how many} spans come out. They cover **{area}** pixels; the curve's own formula says **{area}**.

## Figure: Streams (streams.html)

The buttons are the Nile's own names and stay as they are: Bezier, DecomposeBeziers, SortBy (@x), SortBy (@y), CombineEdgeSamples. Under the picture, for each:

- Bezier: What goes in: two Béziers, the curve and the line back. Six numbers each.
- DecomposeBeziers: Each curve cut in half, and in half again, until every piece lies inside one pixel. A piece says where it is, how much of its pixel lies to its right (a), and how tall it is (h). They come out in the order they lie along the curve, and then along the line back: follow the thin line.
- SortBy (@x): The same samples, in order of x: column by column.
- SortBy (@y): And now by y. The sort keeps what was in order already, so this is row by row, and left to right along each row.
- CombineEdgeSamples: One pass along each row, adding up. Out come spans: a pixel, how covered it is (c), and how many pixels in a row are covered the same (l).

Under the table of numbers:
{how many} tokens; the first 14 are shown.

## Figure: Meaning (meaning.html)

Label over the box you type in: A sum
Label over the slider: x = {value}

The four answers, each a label and then the answer:
- read with **numbers**: its value
- read with **text**: a program
- read with **slopes**: how fast it changes as x does
- read with **trees**: a simpler sum

When the sum cannot be read:
- I did not expect `{character}` there. A sum here is numbers and x, with +, * and brackets.
- A bracket is not closed.
- A sum here is numbers and x, with +, * and brackets.

The equations on that page are the file mooi/examples/arithmetic.mooi, comments and all. They are also a test and an example in the Mooi guide, so edit their comments in that file, not here.

## Figure: Machines (machines.html)

The four buttons (each is followed by its time, such as "· 0.11 ms"):
- the IR as it stands
- JavaScript
- WebAssembly
- WGSL, on the GPU

Caption under the picture:
All four have drawn this curve. The most any pixel differs between them is **{difference}** of full cover.

While waiting: Drawing…

When a machine cannot run it: Not on this machine: {why}.

Over the WebAssembly bytes: a WebAssembly module, {how many} bytes; its first 448:

## Figure: Derivative (derivative.html)

Buttons: roda's exact rasterizer · gezira's · A → · A ↓ · B → · B ↓ · C → · C ↓

Beside the picture:
- as {B →} moves a pixel, the area covered changes by **{number}** pixels: every pixel's slope, added up
- the curve's own formula says **{number}**
- With a slope for every coordinate the curve can go downhill, towards whatever makes its picture more like the grey shape's.

The button: Find the grey shape (and, while it is going: Stop)

---

# On every page

The line across the top: midlands · coverage · streams · meaning · machines · derivative · notebook · source

(The five page names are also the files' names. Say if you want them called something else and I will rename both.)

The foot:
midlands is by Ben Griffiths, MIT licensed. Nile and gezira are Dan Amelang's, from the [STEPS](https://tinlizzie.org/VPRIPapers/) project at Viewpoints Research Institute.

If a figure fails to start: This figure could not start: {why}

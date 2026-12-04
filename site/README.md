# site

The introduction and the short demos: <https://techbelly.github.io/midlands/>.

A page is prose in plain HTML ([pages/](pages/)) with one figure in it, and
a figure is an Elm program ([src/Page/](src/Page/)) that compiles its Nile
in the browser by calling the compiler's modules directly. The pieces the
figures share are in [src/Figure/](src/Figure/): a curve with three points
to drag, source text set to be read.

```sh
npm run site:serve    # from the root: build into site/dist and serve it
```

- [build.mjs](build.mjs) compiles every figure into one file, puts the line
  across the top and the foot on each page, and copies beside them what the
  figures read: gezira's and roda's Nile and the equations. The older pages
  ([../notebook/](../notebook/)) are built under `notebook/`.
- [start.js](start.js) starts each figure with the texts it asks for.
- [host.js](host.js) does what a figure cannot, being Elm: run the code it
  has generated, on the CPU or the GPU, and for the picture page read a
  font and fill a canvas. The figures ask through two ports, declared once
  in [src/Figure/Host.elm](src/Figure/Host.elm).
- [style.css](style.css) is the one stylesheet. Code is set in [fonts/](fonts/)'s
  font, which is JuliaMono cut down to the characters the site shows
  (`tools/site-font.py`): most monospace fonts have no `⟦` or `⟧`. The
  picture page's text is Source Serif 4 cut down to plain Latin
  (`tools/picture-font.py`). `tiger.png` is drawn by
  `npx tsx tools/tiger-png.ts`.

The picture page is the largest. Its picture is [picture.svg](picture.svg),
which [src/Picture/](src/Picture/) reads into shapes and plans the painting
of; [nile/picture.nl](nile/picture.nl) is the little Nile of its own it
adds to gezira and roda; and [flow.js](flow.js) takes a shape's stream
through the Nile processes the plan names. [test/](test/) runs that plan
for the whole picture without a browser. The page reads a small part of
SVG, which `src/Picture/Scene.elm` sets out; a picture that keeps to it
can take this one's place.

To add a page: write `pages/name.html` with a
`<div class="figure" data-figure="Name" data-nile="…">`, write
`src/Page/Name.elm`, and add the page to the list at the top of `build.mjs`.

# midlands

A 2D graphics library in about a thousand lines, a compiler for the
language it is written in, and what follows when a program says only what
its problem is.

**Start at [the site](https://techbelly.github.io/midlands/)**: a short
introduction and five small demos, each a page.

In 2012 Dan Amelang's [gezira](https://github.com/damelang/gezira) showed that
the core of a 2D graphics library like Cairo, which is about 100,000 lines of C,
could be written in about 600 lines of [Nile](https://github.com/damelang/nile),
a language of stream processes. midlands picks that work up again, and then
applies the same idea to the compiler: the meaning of Nile is itself written
in a small language made for the purpose. I've been fascinated by the idea of
using domain specific languages to build a complete computing platform where
all the source code is readable, and readable in the lifespan of a human. This
is a start.

## What is here

| | what it is | size |
|---|---|---|
| [gezira/](gezira/) | Amelang's library, unmodified: Béziers, strokes, a rasterizer, textures, gradients, compositing, filters | 600 lines of Nile |
| [roda/](roda/) | what gezira left out: cubics and matrices, a rasterizer a GPU can run and one exact for its curves, the even-odd rule, dashes, a stroker that needs no order, clipping, mesh gradients, images, filters that are stages, text layout | 450 lines of Nile |
| [mooi/](mooi/) | a small language of equations, for saying what another language means: a guide, examples, and its implementation | 3,000 lines of Elm |
| [umgeni/](umgeni/) | the compiler, Nile to JavaScript, WebAssembly and WGSL. It is written in Elm, and reads what Nile means from [580 lines of mooi](umgeni/meaning/) | 13,800 lines of Elm |
| [runtime/](runtime/) | what a compiled library runs on: streams on the CPU, passes on the GPU | 1,500 lines of TypeScript |
| [site/](site/) | the introduction and the short demos; each figure is an Elm program that compiles its Nile in the browser | |
| [notebook/](notebook/) | the older, longer demos: text from real fonts, the Ghostscript tiger, strokes, a paint editor, Cairo's samples, two experiments with derivatives | |
| [docs/](docs/) | two papers, as they stood when written | |

`npm run sizes` counts these (lines of source, comments included; Elm as
elm-format lays it out, which is long).

## The compiler on one screen

```
Nile source
   │  umgeni/src/Nile/          layout made plain, then the grammar, rule by rule
   ▼
syntax tree
   │  umgeni/src/Umgeni/Elaborate.elm, with umgeni/meaning/*.mooi
   │      the equations that say what Nile means, read with symbols:
   │      what they leave behind is the IR
   ▼
IR: kernels of scalar statements, pipelines of kernels
   │  umgeni/src/Umgeni/Pass/   derivative (if asked), fusion, folding,
   │                            sharing, pruning, tail feeds: a module each
   ▼
   ├─ Umgeni/Js.elm             JavaScript, meant to be read
   ├─ Umgeni/Wasm.elm           WebAssembly, a pipeline a module
   └─ Umgeni/Gpu/               WGSL passes, for pipelines that say their
                                sums may be done in any order
```

The same equations read with numbers are an interpreter
(`umgeni/src/Umgeni/Concrete.elm`), which is what the compiler is tested
against. (The three back ends are under `umgeni/src/` too.)
[umgeni/README.md](umgeni/README.md) goes through it module by module.

## Running it

You need Node 24 or later and [Elm](https://elm-lang.org) 0.19.1
(`npm install --global elm`).

```sh
npm ci
npm test              # every suite: about two minutes, some 650 tests
npm run site:serve    # build the site into site/dist and serve it
```

The site is static, and uses WebGPU where the browser has it. The checks
that need a real GPU run under [Deno](https://deno.com): `npm run
check:lowering` and its neighbours in `package.json`.

## How it is held to account

- **Recordings from the original.** gezira's stroker and paints are checked
  against tokens recorded from Amelang's 2012 runtime.
- **Interpreter against compiler.** Every kernel of every library is run
  both ways on random streams, and must agree to the last bit.
- **The generated code, hashed.** `tools/corpus.json` records a hash of the
  JavaScript, the WebAssembly and the WGSL of every library, so a change
  that should change nothing can show that it did not (`npm run corpus`).
- **The GPU's answers, recorded.** `npm run record:gpu` stores them, and
  `npm test` holds the CPU to them where there is no GPU.

## What is rough

- It is not fast, and nothing here has been tuned against a real engine.
- The compiler refuses what it cannot do, by name and with a reason, and
  the GPU lowering refuses most pipelines: it takes those that declare
  their sums unordered.
- A mistake in Nile is reported by line, not yet by column, and where
  several sources are compiled together it does not say which one.
- The runtime and the notebook's pages are TypeScript; everything else that
  is not Nile or mooi is Elm.

## Credits and licences

midlands is MIT licensed ([LICENSE](LICENSE)). It builds on:

- [Nile and gezira](https://github.com/damelang) by Dan Amelang, part of
  the [VPRI STEPS](https://tinlizzie.org/VPRIPapers/) project (gezira is
  MIT; see [gezira/LICENSE](gezira/LICENSE)).
- [Ohm](https://ohmjs.org) by Alessandro Warth, Patrick Dubroy and others,
  a descendant of OMeta: the grammars of Nile and mooi are written in its
  notation, and it parsed both until the compiler moved to Elm.
- [Source Serif 4](https://github.com/adobe-fonts/source-serif) (SIL OFL
  1.1) and [Twemoji](https://github.com/twitter/twemoji) by way of
  [Twemoji Mozilla](https://github.com/mozilla/twemoji-colr) (graphics
  CC-BY 4.0), used by the notebook's text page; the site's picture page
  reads a cut of Source Serif too. Both licences are in
  [notebook/fonts/](notebook/fonts/).
- [JuliaMono](https://github.com/cormullion/juliamono) by cormullion (SIL
  OFL 1.1), cut down for the site's code ([site/fonts/](site/fonts/)).

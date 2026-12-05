// roda/over.nl: a picture from its painted pixels, each laid over those
// painted before it at the same pixel, said as a sum. It is held to the
// plain way of saying it (fixtures/over-in-order.nl: the pieces at a pixel
// brought together, and each laid over what is there), and that to its own
// oracles: gezira's CompositeOver, one pair at a time, and the mixing
// written out as a loop over an image, which is how a host did it before
// this was Nile. The sum and the plain way do the same arithmetic in
// another order, so they agree to the last place or two and not the last
// bit.
import { describe, expect, it } from 'vitest';
import { compileLibrary } from '../../runtime/compile.js';
import { run } from '../../runtime/cpu/runtime.js';
import { fixture, gezira, roda } from './sources.js';

const sources = [gezira('types.nl'), gezira('texture.nl'), gezira('compositor.nl'), roda('spans.nl'), roda('over.nl'), fixture('over-in-order.nl')];
const js = compileLibrary(sources).api;
const wasm = compileLibrary(sources, { target: 'wasm' }).api;
const copy = (tokens: number[][]) => tokens.map((t) => [...t]);
// Pieces are written here in the order they are painted, the last in front, and MixPainted takes them front first.
const mixedBy = (api: typeof js, pieces: number[][]) => run(api.MixPainted([]), copy(pieces).reverse());
const mixed = (pieces: number[][]) => mixedBy(js, pieces);
const plainlyBy = (api: typeof js, pieces: number[][]) => run(api.MixPixels([]), run(api.Covered([]), copy(pieces)));
const plainly = (pieces: number[][]) => plainlyBy(js, pieces);
const close = (got: number[][], want: number[][]) => {
  expect(got.length).toBe(want.length);
  got.forEach((pixel, i) => pixel.forEach((value, j) => expect(Math.abs(value - want[i][j])).toBeLessThan(1e-12)));
};

// A painted pixel: a colour (its strength, then red, green and blue already
// scaled by it), the pixel's middle, how much of the pixel is covered, and
// how much is not.
type Colour = [number, number, number, number];
const piece = ([a, r, g, b]: Colour, x: number, y: number, covered = 1) => [a, r, g, b, x + 0.5, y + 0.5, covered, 1 - covered];
const blue: Colour = [1, 0, 0, 1];
const halfRed: Colour = [0.5, 0.5, 0, 0];

// The mixing as a host wrote it: every piece into an image, in the order
// the pieces come. What it gives is every pixel with something in it, in
// rows.
function loop(pieces: number[][], width: number, height: number): number[][] {
  const light = new Float64Array(width * height * 4);
  for (const [a, r, g, b, x, y, c] of pieces) {
    const i = (Math.floor(y) * width + Math.floor(x)) * 4;
    const keep = 1 - a * c;
    light[i] = a * c + light[i] * keep;
    light[i + 1] = r * c + light[i + 1] * keep;
    light[i + 2] = g * c + light[i + 2] * keep;
    light[i + 3] = b * c + light[i + 3] * keep;
  }
  const pixels: number[][] = [];
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const i = (y * width + x) * 4;
      if (light[i] !== 0) pixels.push([x + 0.5, y + 0.5, light[i], light[i + 1], light[i + 2], light[i + 3]]);
    }
  }
  return pixels;
}
const inRows = (pixels: number[][]) => [...pixels].sort((p, q) => p[1] - q[1] || p[0] - q[0]);

let seed = 1;
const random = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
function randomPieces(count: number, width: number, height: number): number[][] {
  return Array.from({ length: count }, () => {
    const strength = random() < 0.3 ? 1 : random();
    const colour: Colour = [strength, strength * random(), strength * random(), strength * random()];
    return piece(colour, Math.floor(random() * width), Math.floor(random() * height), random() < 0.5 ? 1 : random());
  });
}

describe('one colour over another (roda/over.nl)', () => {
  it('half-strength red over solid blue is purple, and blue over the red is blue', () => {
    expect(mixed([piece(blue, 2, 3), piece(halfRed, 2, 3)])).toEqual([[2.5, 3.5, 1, 0.5, 0, 0.5]]);
    expect(mixed([piece(halfRed, 2, 3), piece(blue, 2, 3)])).toEqual([[2.5, 3.5, 1, 0, 0, 1]]);
  });

  it('takes a pixel half covered as the colour at half its strength', () => {
    expect(mixed([piece(blue, 0, 0, 0.5)])).toEqual(mixed([piece([0.5, 0, 0, 0.5], 0, 0)]));
    expect(mixed([piece(blue, 0, 0), piece([1, 1, 0, 0], 0, 0, 0.25)])).toEqual([[0.5, 0.5, 1, 0.25, 0, 0.75]]);
  });

  it('keeps the order the pieces came in, whatever came between them', () => {
    const between = [piece(blue, 9, 9), piece(halfRed, 1, 0), piece(blue, 0, 7)];
    const together = mixed([piece(blue, 4, 4), piece(halfRed, 4, 4), piece([0.25, 0, 0.25, 0], 4, 4)]);
    const apart = mixed([piece(blue, 4, 4), between[0], piece(halfRed, 4, 4), between[1], between[2], piece([0.25, 0, 0.25, 0], 4, 4)]);
    expect(apart.filter(([x, y]) => x === 4.5 && y === 4.5)).toEqual(together);
    expect(apart.length).toBe(4);
  });

  it('says one pixel for each place a piece was at, and none for a stream of nothing', () => {
    expect(mixed([])).toEqual([]);
    const pixels = mixed(randomPieces(500, 12, 9));
    expect(new Set(pixels.map(([x, y]) => `${x},${y}`)).size).toBe(pixels.length);
    // A piece with nothing in it is still a piece at a pixel; the plain way leaves that pixel out.
    expect(mixed([piece([0, 0, 0, 0], 3, 3)])).toEqual([[3.5, 3.5, 0, 0, 0, 0]]);
    expect(plainly([piece([0, 0, 0, 0], 3, 3)])).toEqual([]);
  });

  it('is the picture the plain way gives, in JavaScript and in WebAssembly', () => {
    for (const [count, width, height] of [[40, 3, 3], [600, 16, 11], [5000, 40, 30]]) {
      const pieces = randomPieces(count, width, height);
      for (const api of [js, wasm]) close(mixedBy(api, pieces), plainlyBy(api, pieces));
    }
  });

  it('is Covered and then MixFrontFirst, and may be given its pieces a few at a time', () => {
    const pieces = randomPieces(600, 16, 11);
    const frontFirst = copy(pieces).reverse();
    expect(run(js.MixFrontFirst([]), run(js.Covered([]), copy(frontFirst)))).toEqual(mixed(pieces));
    const picture = js.MixPainted([]);
    const pixels: number[][] = [];
    picture.setEmit((pixel) => void pixels.push(pixel));
    for (let at = 0; at < frontFirst.length; at += 37) picture.pushAll!(frontFirst.slice(at, at + 37));
    picture.end();
    expect(pixels).toEqual(mixed(pieces));
  });

  it('is the same in JavaScript and in WebAssembly, to the last bit', () => {
    const pieces = randomPieces(3000, 25, 14);
    const [byJs, byWasm] = [js, wasm].map((api) => mixedBy(api, pieces));
    expect(byJs.length).toBe(byWasm.length);
    byJs.forEach((pixel, i) => pixel.forEach((value, j) => expect(Object.is(value, byWasm[i][j])).toBe(true)));
  });
});

describe('the plain way it is held to (fixtures/over-in-order.nl)', () => {
  it('is gezira\'s CompositeOver, a pair at a time, to the last bit', () => {
    for (let trial = 0; trial < 200; trial++) {
      const [under, top] = randomPieces(2, 1, 1).map((p) => [p[0], p[1], p[2], p[3]] as Colour);
      const [geziras] = run(js.CompositeOver([]), [[...top, ...under]]);
      const [[, , ...ours]] = plainly([piece(under, 0, 0), piece(top, 0, 0)]);
      ours.forEach((value, i) => expect(Object.is(value, geziras[i])).toBe(true));
    }
  });

  it('agrees with the loop to the last bit, in JavaScript and in WebAssembly', () => {
    for (const [count, width, height] of [[40, 3, 3], [600, 16, 11], [5000, 40, 30]]) {
      const pieces = randomPieces(count, width, height);
      const want = loop(pieces, width, height);
      for (const api of [js, wasm]) {
        const got = inRows(plainlyBy(api, pieces));
        expect(got.length).toBe(want.length);
        got.forEach((pixel, i) => pixel.forEach((value, j) => expect(Object.is(value, want[i][j]), `pixel ${i}, number ${j}: ${value} and ${want[i][j]}`).toBe(true)));
      }
    }
  });
});

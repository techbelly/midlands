// The tiger as a picture file, for the site's front page: drawn by the same
// compiled Nile the tiger page runs, on the CPU, and written as a PNG.
//
// Run: npx tsx tools/tiger-png.ts [size] [file]
import { writeFileSync } from 'node:fs';
import { crc32, deflateSync } from 'node:zlib';
import { compileLibraryFile, read } from '../notebook/src/sources.js';
import { blankImage } from '../notebook/src/vector/spans.js';
import { parseSvg } from '../notebook/src/vector/svg.js';
import { drawTiger, fitView } from '../notebook/src/vector/tiger.js';

const size = Number(process.argv[2] ?? 720);
const file = process.argv[3] ?? 'site/tiger.png';

const library = compileLibraryFile('notebook/nl/vector.nl-lib');
const img = blankImage(size, size);
img.data.fill(255); // white paper
drawTiger(img, parseSvg(read('notebook/tiger.svg'), library.api), fitView(size, size), library.api);

// A PNG is a signature and chunks: a header, the pixels (each row behind a
// byte that says "not filtered", then deflated), and an end.
const chunk = (type: string, data: Uint8Array): Buffer => {
  const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
  const out = Buffer.alloc(body.length + 8);
  out.writeUInt32BE(data.length, 0);
  body.copy(out, 4);
  out.writeUInt32BE(crc32(body), body.length + 4);
  return out;
};
const header = Buffer.alloc(13);
header.writeUInt32BE(size, 0);
header.writeUInt32BE(size, 4);
header.set([8, 6, 0, 0, 0], 8); // 8 bits a channel, RGBA
const rows = Buffer.alloc(size * (size * 4 + 1));
for (let y = 0; y < size; y++) rows.set(img.data.subarray(y * size * 4, (y + 1) * size * 4), y * (size * 4 + 1) + 1);
writeFileSync(file, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', header), chunk('IDAT', deflateSync(rows, { level: 9 })), chunk('IEND', new Uint8Array())]));
console.log(`${file}: the tiger at ${size} × ${size}`);

#!/usr/bin/env node
/**
 * Generate crisp, accessible monochrome Matryoshka-nested-square PNG icons
 * (16x16, 48x48, 128x128) using pure Node zlib (24-bit RGB, zero alpha, zero EXIF/tEXt chunks).
 */

import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ASSETS_DIR = path.resolve(__dirname, '../extension/src/assets');

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c ^= buf[i];
    for (let k = 0; k < 8; k += 1) {
      c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
    }
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type, data) {
  const typeBuf = Buffer.from(type, 'ascii');
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(data.length, 0);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf]);
}

function encodeRgbPng(size, pixelFn) {
  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 2; // color type: Truecolor RGB (24-bit, no alpha)
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const rowBytes = 1 + size * 3;
  const raw = Buffer.alloc(rowBytes * size);

  for (let y = 0; y < size; y += 1) {
    const rowStart = y * rowBytes;
    raw[rowStart] = 0; // filter type 0
    for (let x = 0; x < size; x += 1) {
      const [r, g, b] = pixelFn(x, y, size);
      const off = rowStart + 1 + x * 3;
      raw[off] = r;
      raw[off + 1] = g;
      raw[off + 2] = b;
    }
  }

  const compressed = zlib.deflateSync(raw, { level: 9 });
  return Buffer.concat([
    signature,
    makeChunk('IHDR', ihdr),
    makeChunk('IDAT', compressed),
    makeChunk('IEND', Buffer.alloc(0))
  ]);
}

/**
 * Draw concentric monochrome Matryoshka squares (pure #000000 and #FFFFFF).
 */
function matryoshkaPixel(x, y, size) {
  const distEdge = Math.min(x, y, size - 1 - x, size - 1 - y);
  const ratio = distEdge / size;

  // Outer black frame -> white ring -> middle black frame -> white ring -> inner black core
  if (ratio < 0.14) return [0, 0, 0];
  if (ratio < 0.24) return [255, 255, 255];
  if (ratio < 0.34) return [0, 0, 0];
  if (ratio < 0.42) return [255, 255, 255];
  return [0, 0, 0];
}

fs.mkdirSync(ASSETS_DIR, { recursive: true });
for (const size of [16, 48, 128]) {
  const png = encodeRgbPng(size, matryoshkaPixel);
  const outPath = path.join(ASSETS_DIR, `icon-${size}.png`);
  fs.writeFileSync(outPath, png);
  console.log(`Generated ${outPath} (${png.length} bytes, 24-bit RGB, zero metadata)`);
}

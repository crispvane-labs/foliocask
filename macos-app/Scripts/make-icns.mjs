#!/usr/bin/env node
/**
 * Generate a complete macOS .iconset (16x16 through 1024x1024) of Foliocask's
 * monochrome Matryoshka nested-squares icon (24-bit RGB, zero metadata) and
 * compile it into AppIcon.icns via macOS iconutil.
 */

import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { execSync } from 'node:child_process';

const outIcns = process.argv[2];
if (!outIcns) {
  console.error('Usage: node make-icns.mjs <output-AppIcon.icns>');
  process.exit(1);
}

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

function encodeRgbaPng(size, pixelFn) {
  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA for macOS rounded-squircle icon corners
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const rowBytes = 1 + size * 4;
  const raw = Buffer.alloc(rowBytes * size);

  for (let y = 0; y < size; y += 1) {
    const rowStart = y * rowBytes;
    raw[rowStart] = 0;
    for (let x = 0; x < size; x += 1) {
      const [r, g, b, a] = pixelFn(x, y, size);
      const off = rowStart + 1 + x * 4;
      raw[off] = r;
      raw[off + 1] = g;
      raw[off + 2] = b;
      raw[off + 3] = a;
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
 * Draw macOS rounded-square monochrome Matryoshka icon (#000000 & #FFFFFF).
 */
function matryoshkaMacIconPixel(x, y, size) {
  const pad = size * 0.08;
  const inner = size - pad * 2;
  const rx = x - pad;
  const ry = y - pad;

  if (rx < 0 || ry < 0 || rx >= inner || ry >= inner) {
    return [0, 0, 0, 0];
  }

  // Rounded corners (22% of inner width — standard macOS app icon curvature)
  const radius = inner * 0.22;
  const cx = rx < radius ? radius : rx > inner - radius ? inner - radius : rx;
  const cy = ry < radius ? radius : ry > inner - radius ? inner - radius : ry;
  const dx = rx - cx;
  const dy = ry - cy;
  if (dx * dx + dy * dy > radius * radius) {
    return [0, 0, 0, 0];
  }

  const distEdge = Math.min(rx, ry, inner - 1 - rx, inner - 1 - ry);
  const ratio = distEdge / inner;

  // Concentric high-contrast Matryoshka layers
  if (ratio < 0.14) return [0, 0, 0, 255];
  if (ratio < 0.23) return [255, 255, 255, 255];
  if (ratio < 0.33) return [0, 0, 0, 255];
  if (ratio < 0.41) return [255, 255, 255, 255];
  return [0, 0, 0, 255];
}

const chunks = [];
const icnsSpecs = [
  ['icp4', 16],
  ['icp5', 32],
  ['icp6', 64],
  ['ic07', 128],
  ['ic08', 256],
  ['ic09', 512],
  ['ic10', 1024],
  ['ic11', 32],
  ['ic12', 64],
  ['ic13', 256],
  ['ic14', 512]
];

for (const [ostype, px] of icnsSpecs) {
  const png = encodeRgbaPng(px, matryoshkaMacIconPixel);
  const header = Buffer.alloc(8);
  header.write(ostype, 0, 4, 'ascii');
  header.writeUInt32BE(8 + png.length, 4);
  chunks.push(header, png);
}

const body = Buffer.concat(chunks);
const fileHeader = Buffer.alloc(8);
fileHeader.write('icns', 0, 4, 'ascii');
fileHeader.writeUInt32BE(8 + body.length, 4);

fs.mkdirSync(path.dirname(path.resolve(outIcns)), { recursive: true });
fs.writeFileSync(outIcns, Buffer.concat([fileHeader, body]));
console.log(`Generated macOS AppIcon.icns: ${outIcns} (${8 + body.length} bytes)`);

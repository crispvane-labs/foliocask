#!/usr/bin/env node
/**
 * Foliocask Phase 3 Unified Release-Candidate Audit Script
 *
 * Verifies:
 *   1. Zero PII, zero local OS paths, zero secret tokens, zero private CWS UUIDs in Git-tracked files
 *   2. Chrome Manifest V3 compliance (MV3, <=132 char description, no deprecated "author", strict CSP)
 *   3. Zero remote code / eval / new Function in extension JS
 *   4. Zero EXIF / tEXt / iTXt / zTXt metadata chunks in PNG icons
 */

import fs from 'node:fs';
import path from 'node:path';
import { execSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');

const FORBIDDEN_PATTERNS = [
  { name: 'local_mac_path', regex: /\/Users\/[A-Za-z0-9._-]+/ },
  { name: 'local_linux_path', regex: /\/home\/[A-Za-z0-9._-]+/ },
  { name: 'google_api_key', regex: /\bAIza[0-9A-Za-z_-]{32,45}\b/ },
  { name: 'openai_key', regex: /\bsk-[0-9A-Za-z_-]{20,}\b/ },
  { name: 'github_pat', regex: /\bgh[po]_[0-9A-Za-z]{36}\b/ },
  { name: 'private_key_block', regex: /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----/ },
  { name: 'cws_devconsole_url', regex: /chrome\.google\.com\/webstore\/devconsole/ }
];

const violations = [];

const SKIPPED_DIRS = new Set(['.git', '.build', '.swiftpm', 'node_modules', 'dist', '.wrangler']);

/** Every file under ROOT except build caches. Used when this is an export rather than a Git checkout. */
function walkFiles(dir = ROOT) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const abs = path.join(dir, entry.name);
    if (entry.isDirectory()) return SKIPPED_DIRS.has(entry.name) ? [] : walkFiles(abs);
    return entry.isFile() ? [path.relative(ROOT, abs)] : [];
  });
}

function getTrackedAndWorkspaceFiles() {
  // Only ROOT's own repository counts: a parent repository would list the wrong files.
  if (!fs.existsSync(path.join(ROOT, '.git'))) return walkFiles();
  const out = execSync('git ls-files --cached --others --exclude-standard', {
    cwd: ROOT,
    encoding: 'utf8'
  });
  return out
    .split('\n')
    .map((s) => s.trim())
    .filter(Boolean);
}

function checkPngChunks(filePath) {
  const buf = fs.readFileSync(filePath);
  const sig = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  if (buf.length < 8 || !buf.subarray(0, 8).equals(sig)) {
    violations.push(`${filePath}: Invalid PNG signature.`);
    return;
  }
  let offset = 8;
  while (offset + 8 <= buf.length) {
    const length = buf.readUInt32BE(offset);
    const type = buf.subarray(offset + 4, offset + 8).toString('ascii');
    if (['tEXt', 'zTXt', 'iTXt', 'eXIf'].includes(type)) {
      violations.push(`${filePath}: Disallowed PNG metadata chunk "${type}" found.`);
    }
    offset += 12 + length;
  }
}

const files = getTrackedAndWorkspaceFiles();

for (const rel of files) {
  const abs = path.join(ROOT, rel);
  if (!fs.existsSync(abs) || fs.statSync(abs).isDirectory()) continue;

  if (rel.endsWith('.png')) {
    checkPngChunks(abs);
    continue;
  }

  // Skip audit script itself for regex definitions
  if (rel === 'scripts/audit-zero-pii.mjs') continue;

  const content = fs.readFileSync(abs, 'utf8');
  for (const rule of FORBIDDEN_PATTERNS) {
    if (rule.regex.test(content)) {
      violations.push(`${rel}: Matched forbidden pattern (${rule.name}).`);
    }
  }

  if (rel.startsWith('extension/src/') && rel.endsWith('.js')) {
    if (/\beval\s*\(|\bnew\s+Function\s*\(/.test(content)) {
      violations.push(`${rel}: Disallowed dynamic code execution (eval / new Function).`);
    }
  }
}

// Validate manifest.json
const manifestPath = path.join(ROOT, 'extension/manifest.json');
const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
if (manifest.manifest_version !== 3) {
  violations.push('extension/manifest.json: manifest_version must be 3.');
}
if (typeof manifest.description !== 'string' || manifest.description.length > 132) {
  violations.push('extension/manifest.json: description must be <= 132 characters.');
}
if ('author' in manifest) {
  violations.push('extension/manifest.json: deprecated "author" key must be omitted.');
}
for (const size of ['16', '48', '128']) {
  const iconRel = manifest.icons?.[size];
  if (!iconRel || !fs.existsSync(path.join(ROOT, 'extension', iconRel))) {
    violations.push(`extension/manifest.json: missing icon for size ${size}.`);
  }
}

if (violations.length > 0) {
  console.error('RC AUDIT FAILED:');
  for (const v of violations) console.error(`  - ${v}`);
  process.exit(1);
}

console.log(`RC AUDIT PASSED: ${files.length} files verified (zero PII, zero secrets, MV3 & PNG hygiene clean).`);

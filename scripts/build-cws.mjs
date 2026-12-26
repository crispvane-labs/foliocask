#!/usr/bin/env node
/**
 * Foliocask Dual-Target Chrome Web Store Packager
 *
 * Outputs strictly to untracked dist/cws/ (blocked by .gitignore):
 *   - Copies only runtime-essential extension files (manifest.json + src/)
 *   - Excludes tests/, package.json, .git, .DS_Store, and dev scripts
 *   - Optionally injects CWS publisher attribution into the untracked store bundle
 *     via CWS_DEVELOPER_NAME / CWS_DEVELOPER_EMAIL env vars (zero PII in Git)
 *   - Produces dist/cws/foliocask-<version>-cws.zip with manifest.json at archive root
 */

import fs from 'node:fs';
import path from 'node:path';
import { execSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');
const EXT_DIR = path.join(ROOT, 'extension');
const DIST_DIR = path.join(ROOT, 'dist', 'cws');
const STAGE_DIR = path.join(DIST_DIR, 'stage');

const manifest = JSON.parse(fs.readFileSync(path.join(EXT_DIR, 'manifest.json'), 'utf8'));
const version = manifest.version || '0.1.0';
const zipName = `foliocask-${version}-cws.zip`;
const zipPath = path.join(DIST_DIR, zipName);

fs.rmSync(STAGE_DIR, { recursive: true, force: true });
fs.mkdirSync(STAGE_DIR, { recursive: true });

// Copy only runtime-essential files
fs.copyFileSync(path.join(EXT_DIR, 'manifest.json'), path.join(STAGE_DIR, 'manifest.json'));
fs.cpSync(path.join(EXT_DIR, 'src'), path.join(STAGE_DIR, 'src'), { recursive: true });

// Optional CWS developer attribution injection (strictly into untracked dist/cws/ stage)
const devName = (process.env.CWS_DEVELOPER_NAME || '').trim();
const devEmail = (process.env.CWS_DEVELOPER_EMAIL || '').trim();
if (devName && devEmail) {
  const optionsHtmlPath = path.join(STAGE_DIR, 'src/ui/options.html');
  let html = fs.readFileSync(optionsHtmlPath, 'utf8');
  const footer = `\n      <footer style="font-size:12px;border-top:1px solid var(--fc-border);padding-top:10px;">Developer: ${devName} (<a href="mailto:${devEmail}" style="color:var(--fc-fg);">${devEmail}</a>)</footer>\n    </main>`;
  html = html.replace('    </main>', footer);
  fs.writeFileSync(optionsHtmlPath, html);
}

// Build clean root-manifest.json ZIP
if (fs.existsSync(zipPath)) fs.rmSync(zipPath);
execSync(`zip -r -X "${zipPath}" manifest.json src/`, { cwd: STAGE_DIR, stdio: 'inherit' });

const stats = fs.statSync(zipPath);
console.log(`Built CWS package: ${zipName} (${stats.size} bytes)`);

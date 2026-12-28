/**
 * Foliocask Cloudflare Workers + D1 + R2 Secure Edge Gateway
 *
 * Routes:
 *   - POST   /api/v1/bundles          Create a Public or Private Matryoshka bundle
 *   - GET    /api/v1/bundles          List bundles owned by Bearer Owner Token
 *   - PATCH  /api/v1/bundles/:id      Update expiry, maxReads, or rotate Private token
 *   - DELETE /api/v1/bundles/:id      Instantly revoke & delete R2 object (HTTP 410)
 *   - GET    /s/:id                   Serve Public bundle (HTML / Markdown / JSON)
 *   - GET    /p/:token                Serve Private capability bundle (HTML / Markdown / JSON / E2EE)
 *   - GET    /health                  Health check
 */

import {
  sha256Hex,
  generatePublicId,
  generatePrivateToken,
  escapeHtml
} from './crypto-utils.js';
import { MANAGE_HTML, MANAGE_JS } from './manage-ui.js';

export const MAX_BODY_BYTES = 2 * 1024 * 1024; // 2 MB

function securityHeaders(extra = {}) {
  return {
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    'X-Robots-Tag': 'noindex, nofollow, noarchive',
    'Referrer-Policy': 'no-referrer',
    'Cache-Control': 'private, no-store',
    'Content-Security-Policy':
      "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    ...extra
  };
}

function corsHeaders(request) {
  const origin = request.headers.get('Origin') || '';
  const allowed =
    origin.startsWith('chrome-extension://') ||
    origin === 'https://foliocask.crispvanelabs.com' ||
    origin.startsWith('http://localhost:') ||
    origin.startsWith('http://127.0.0.1:');

  if (!allowed) return {};
  return {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Methods': 'GET, POST, PATCH, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
    'Vary': 'Origin'
  };
}

function jsonResponse(data, status = 200, request = null) {
  const cors = request ? corsHeaders(request) : {};
  return new Response(JSON.stringify(data), {
    status,
    headers: securityHeaders({
      'Content-Type': 'application/json; charset=utf-8',
      ...cors
    })
  });
}

async function authenticateOwner(request) {
  const auth = request.headers.get('Authorization') || '';
  const match = /^Bearer\s+([A-Za-z0-9._-]{24,128})$/.exec(auth.trim());
  if (!match) return null;
  return sha256Hex(match[1]);
}

function isExpiredOrRevoked(row, nowMs) {
  if (row.revoked_at) return { blocked: true, reason: 'revoked' };
  if (row.expires_at) {
    const expMs = Date.parse(row.expires_at);
    // An unreadable expiry counts as expired, never as "no expiry".
    if (Number.isNaN(expMs) || expMs <= nowMs) {
      return { blocked: true, reason: 'expired' };
    }
  }
  if (row.max_reads !== null && row.max_reads !== undefined && row.read_count >= row.max_reads) {
    return { blocked: true, reason: 'read_limit_reached' };
  }
  return { blocked: false, reason: null };
}

/** Read a JSON object body, or return the error Response to send. */
async function readJsonObject(request) {
  const tooLarge = () => ({ error: jsonResponse({ error: 'Payload exceeds 2 MB limit.' }, 413, request) });
  if (Number(request.headers.get('Content-Length')) > MAX_BODY_BYTES) return tooLarge();
  const rawText = await request.text();
  if (new TextEncoder().encode(rawText).length > MAX_BODY_BYTES) return tooLarge();
  try {
    const value = JSON.parse(rawText);
    if (value && typeof value === 'object' && !Array.isArray(value)) return { value };
  } catch {
    // Reported below
  }
  return { error: jsonResponse({ error: 'Invalid JSON body.' }, 400, request) };
}

/** null means unlimited; undefined means invalid. */
function parseMaxReads(raw) {
  if (raw === null || raw === undefined || raw === '') return null;
  const n = typeof raw === 'string' ? Number(raw) : raw;
  return Number.isInteger(n) && n >= 1 && n <= 100000 ? n : undefined;
}

function isEncryptedEnvelope(value) {
  return Boolean(value) && ['salt', 'iv', 'ciphertext'].every((key) => typeof value[key] === 'string' && value[key]);
}

function renderHtmlBundle(row, markdownText) {
  const title = escapeHtml(row.title || 'Foliocask Matryoshka Bundle');
  const body = escapeHtml(markdownText || '');
  const expiresLabel = row.expires_at ? escapeHtml(row.expires_at) : 'Never';
  const visibility = escapeHtml(row.visibility);

  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="robots" content="noindex, nofollow, noarchive" />
  <meta name="referrer" content="no-referrer" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>${title} — Foliocask</title>
  <style>
    :root { color-scheme: light dark; }
    body {
      margin: 0; padding: 24px;
      background: #ffffff; color: #000000;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      line-height: 1.6;
    }
    @media (prefers-color-scheme: dark) {
      body { background: #000000; color: #ffffff; }
      pre { border-color: #ffffff; }
    }
    main { max-width: 860px; margin: 0 auto; }
    .meta { font-size: 13px; margin-bottom: 16px; }
    pre {
      white-space: pre-wrap; word-wrap: break-word;
      padding: 16px; border: 2px solid #000000; border-radius: 8px;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13px;
    }
  </style>
</head>
<body>
  <main>
    <article>
      <h1>${title}</h1>
      <p class="meta">Visibility: <strong>${visibility}</strong> | Notebooks: <strong>${Number(row.notebook_count) || 0}</strong> | Expires: <strong>${expiresLabel}</strong></p>
      <pre>${body}</pre>
    </article>
  </main>
</body>
</html>`;
}

async function handleCreateBundle(request, env, ownerHash) {
  const { value: payload, error } = await readJsonObject(request);
  if (error) return error;

  const visibility = payload.visibility === 'public' ? 'public' : 'private';
  const e2ee = Boolean(payload.e2ee && visibility === 'private');
  if (e2ee && !isEncryptedEnvelope(payload.ciphertext)) {
    return jsonResponse({ error: 'E2EE bundles must include an encrypted payload.' }, 400, request);
  }
  const title = String(payload.title || 'Foliocask Notebook Bundle').trim().slice(0, 160);
  const notebookCount = Math.max(0, Number.parseInt(payload.notebookCount, 10) || 0);

  let expiresAt = null;
  if (payload.expiresAt !== null && payload.expiresAt !== undefined && payload.expiresAt !== '') {
    const parsedExp = Date.parse(payload.expiresAt);
    if (Number.isNaN(parsedExp)) {
      return jsonResponse({ error: 'Invalid expiresAt ISO timestamp.' }, 400, request);
    }
    expiresAt = new Date(parsedExp).toISOString();
  }

  const maxReads = parseMaxReads(payload.maxReads);
  if (maxReads === undefined) {
    return jsonResponse({ error: 'maxReads must be between 1 and 100000.' }, 400, request);
  }

  const createdAt = new Date().toISOString();
  const id = visibility === 'public' ? generatePublicId(12) : `priv_${generatePublicId(12)}`;
  const privateToken = visibility === 'private' ? generatePrivateToken() : null;
  const tokenHash = privateToken ? await sha256Hex(privateToken) : null;
  const r2Key = `bundles/${id}.json`;

  const storedObject = {
    id,
    visibility,
    e2ee,
    title,
    createdAt,
    expiresAt,
    // Plaintext sent alongside an encrypted payload is dropped, not stored.
    bundle: e2ee ? null : payload.bundle || null,
    markdown: !e2ee && typeof payload.markdown === 'string' ? payload.markdown : '',
    ciphertext: e2ee ? payload.ciphertext : null
  };

  await env.BUNDLES.put(r2Key, JSON.stringify(storedObject), {
    httpMetadata: { contentType: 'application/json; charset=utf-8' }
  });

  await env.DB.prepare(
    `INSERT INTO bundles (id, owner_hash, visibility, token_hash, e2ee, title, notebook_count, r2_key, created_at, expires_at, max_reads, read_count, revoked_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, NULL)`
  )
    .bind(
      id,
      ownerHash,
      visibility,
      tokenHash,
      e2ee ? 1 : 0,
      title,
      notebookCount,
      r2Key,
      createdAt,
      expiresAt,
      maxReads
    )
    .run()
    .catch(async (err) => {
      // Without a row nothing could ever find or purge this object.
      await env.BUNDLES.delete(r2Key);
      throw err;
    });

  const origin = env.PUBLIC_ORIGIN || new URL(request.url).origin;
  const shareUrl =
    visibility === 'public' ? `${origin}/s/${id}` : `${origin}/p/${privateToken}`;

  return jsonResponse(
    {
      id,
      visibility,
      e2ee,
      title,
      notebookCount,
      shareUrl,
      createdAt,
      expiresAt,
      maxReads
    },
    201,
    request
  );
}

async function handleListBundles(request, env, ownerHash) {
  const origin = env.PUBLIC_ORIGIN || new URL(request.url).origin;
  const { results } = await env.DB.prepare(
    `SELECT id, visibility, e2ee, title, notebook_count, created_at, expires_at, max_reads, read_count, revoked_at
     FROM bundles WHERE owner_hash = ? ORDER BY created_at DESC`
  )
    .bind(ownerHash)
    .all();

  const nowMs = Date.now();
  const items = (results || []).map((row) => {
    const status = isExpiredOrRevoked(row, nowMs);
    return {
      id: row.id,
      visibility: row.visibility,
      e2ee: Boolean(row.e2ee),
      title: row.title,
      notebookCount: row.notebook_count,
      createdAt: row.created_at,
      expiresAt: row.expires_at,
      maxReads: row.max_reads,
      readCount: row.read_count,
      revokedAt: row.revoked_at,
      status: status.blocked ? status.reason : 'active',
      publicUrl: row.visibility === 'public' ? `${origin}/s/${row.id}` : null
    };
  });

  return jsonResponse({ items }, 200, request);
}

async function handlePatchBundle(request, env, ownerHash, id) {
  const existing = await env.DB.prepare(
    'SELECT * FROM bundles WHERE id = ? AND owner_hash = ?'
  )
    .bind(id, ownerHash)
    .first();

  if (!existing) {
    return jsonResponse({ error: 'Bundle not found.' }, 404, request);
  }
  if (existing.revoked_at) {
    return jsonResponse({ error: 'Cannot modify a revoked bundle.' }, 410, request);
  }

  const { value: body, error } = await readJsonObject(request);
  if (error) return error;

  let nextExpiresAt = existing.expires_at;
  if ('expiresAt' in body) {
    if (body.expiresAt === null || body.expiresAt === '') {
      nextExpiresAt = null;
    } else {
      const ms = Date.parse(body.expiresAt);
      if (Number.isNaN(ms)) {
        return jsonResponse({ error: 'Invalid expiresAt ISO timestamp.' }, 400, request);
      }
      nextExpiresAt = new Date(ms).toISOString();
    }
  }

  let nextMaxReads = existing.max_reads;
  if ('maxReads' in body) {
    nextMaxReads = parseMaxReads(body.maxReads);
    if (nextMaxReads === undefined) {
      return jsonResponse({ error: 'maxReads must be between 1 and 100000.' }, 400, request);
    }
  }

  let nextTokenHash = existing.token_hash;
  let rotatedShareUrl = null;
  if (body.rotateToken === true && existing.visibility === 'private') {
    const newToken = generatePrivateToken();
    nextTokenHash = await sha256Hex(newToken);
    const origin = env.PUBLIC_ORIGIN || new URL(request.url).origin;
    rotatedShareUrl = `${origin}/p/${newToken}`;
  }

  await env.DB.prepare(
    'UPDATE bundles SET expires_at = ?, max_reads = ?, token_hash = ? WHERE id = ? AND owner_hash = ?'
  )
    .bind(nextExpiresAt, nextMaxReads, nextTokenHash, id, ownerHash)
    .run();

  return jsonResponse(
    {
      id,
      expiresAt: nextExpiresAt,
      maxReads: nextMaxReads,
      ...(rotatedShareUrl ? { shareUrl: rotatedShareUrl } : {})
    },
    200,
    request
  );
}

async function handleDeleteBundle(request, env, ownerHash, id) {
  const existing = await env.DB.prepare(
    'SELECT id, r2_key FROM bundles WHERE id = ? AND owner_hash = ?'
  )
    .bind(id, ownerHash)
    .first();

  if (!existing) {
    return jsonResponse({ error: 'Bundle not found.' }, 404, request);
  }

  const revokedAt = new Date().toISOString();
  await env.BUNDLES.delete(existing.r2_key);
  await env.DB.prepare(
    'UPDATE bundles SET revoked_at = ?, token_hash = NULL WHERE id = ? AND owner_hash = ?'
  )
    .bind(revokedAt, id, ownerHash)
    .run();

  return jsonResponse({ id, status: 'revoked', revokedAt }, 200, request);
}

async function serveBundleRow(request, env, row) {
  if (!row) {
    return new Response('Bundle not found.', { status: 404, headers: securityHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }) });
  }

  const check = isExpiredOrRevoked(row, Date.now());
  if (check.blocked) {
    return new Response(`This Foliocask bundle is no longer available (${check.reason}).`, {
      status: 410,
      headers: securityHeaders({ 'Content-Type': 'text/plain; charset=utf-8' })
    });
  }

  const obj = await env.BUNDLES.get(row.r2_key);
  if (!obj) {
    return new Response('Bundle payload has been purged.', {
      status: 410,
      headers: securityHeaders({ 'Content-Type': 'text/plain; charset=utf-8' })
    });
  }

  const payload = JSON.parse(await obj.text());

  // Claim one read atomically, so that concurrent requests cannot exceed max_reads.
  const claim = await env.DB.prepare(
    'UPDATE bundles SET read_count = read_count + 1 WHERE id = ? AND (max_reads IS NULL OR read_count < max_reads)'
  )
    .bind(row.id)
    .run();
  if (claim.meta.changes === 0) {
    return new Response('This Foliocask bundle is no longer available (read_limit_reached).', {
      status: 410,
      headers: securityHeaders({ 'Content-Type': 'text/plain; charset=utf-8' })
    });
  }

  const url = new URL(request.url);
  const fmt = (url.searchParams.get('format') || '').toLowerCase();
  const accept = (request.headers.get('Accept') || '').toLowerCase();

  if (fmt === 'json' || accept.includes('application/json')) {
    return new Response(JSON.stringify(payload), {
      status: 200,
      headers: securityHeaders({ 'Content-Type': 'application/json; charset=utf-8' })
    });
  }

  if (fmt === 'md' || accept.includes('text/markdown') || accept.includes('text/plain')) {
    const md = row.e2ee
      ? '# Encrypted Foliocask Bundle (E2EE)\n\nThis bundle is client-side AES-256-GCM encrypted and requires the passphrase in a browser to decrypt.\n'
      : payload.markdown || '';
    return new Response(md, {
      status: 200,
      headers: securityHeaders({ 'Content-Type': 'text/markdown; charset=utf-8' })
    });
  }

  const html = renderHtmlBundle(
    row,
    row.e2ee
      ? 'This bundle is protected with client-side AES-256-GCM encryption (E2EE). Use the Foliocask decryptor with your passphrase.'
      : payload.markdown || ''
  );

  return new Response(html, {
    status: 200,
    headers: securityHeaders({ 'Content-Type': 'text/html; charset=utf-8' })
  });
}

/**
 * Scheduled Cron handler: purge expired or revoked R2 objects and D1 rows.
 */
export async function purgeExpiredBundles(env, nowIso = new Date().toISOString()) {
  const { results } = await env.DB.prepare(
    `SELECT id, r2_key FROM bundles
     WHERE revoked_at IS NOT NULL OR (expires_at IS NOT NULL AND expires_at <= ?)`
  )
    .bind(nowIso)
    .all();

  let purged = 0;
  for (const row of results || []) {
    try {
      await env.BUNDLES.delete(row.r2_key);
      await env.DB.prepare('DELETE FROM bundles WHERE id = ?').bind(row.id).run();
      purged += 1;
    } catch (err) {
      // The row stays, so the next run retries it.
      console.error(`Purge failed for bundle ${row.id}: ${err.message}`);
    }
  }
  return purged;
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: securityHeaders(corsHeaders(request)) });
    }

    const url = new URL(request.url);
    const { pathname } = url;

    if (pathname === '/health' && request.method === 'GET') {
      return jsonResponse({ status: 'ok', service: 'foliocask-gateway' }, 200, request);
    }

    if (pathname === '/manage' && request.method === 'GET') {
      return new Response(MANAGE_HTML, {
        status: 200,
        headers: securityHeaders({
          'Content-Type': 'text/html; charset=utf-8',
          'Content-Security-Policy':
            "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        })
      });
    }

    if (pathname === '/manage.js' && request.method === 'GET') {
      return new Response(MANAGE_JS, {
        status: 200,
        headers: securityHeaders({
          'Content-Type': 'application/javascript; charset=utf-8'
        })
      });
    }

    // Authenticated Owner API
    if (pathname.startsWith('/api/v1/bundles')) {
      const ownerHash = await authenticateOwner(request);
      if (!ownerHash) {
        return jsonResponse({ error: 'Missing or invalid Owner Bearer Token.' }, 401, request);
      }

      if (pathname === '/api/v1/bundles' && request.method === 'POST') {
        return handleCreateBundle(request, env, ownerHash);
      }
      if (pathname === '/api/v1/bundles' && request.method === 'GET') {
        return handleListBundles(request, env, ownerHash);
      }

      const idMatch = /^\/api\/v1\/bundles\/([A-Za-z0-9_-]{6,64})$/.exec(pathname);
      if (idMatch) {
        const bundleId = idMatch[1];
        if (request.method === 'PATCH') {
          return handlePatchBundle(request, env, ownerHash, bundleId);
        }
        if (request.method === 'DELETE') {
          return handleDeleteBundle(request, env, ownerHash, bundleId);
        }
      }

      return jsonResponse({ error: 'Method or route not allowed.' }, 405, request);
    }

    // Public bundle route: /s/:id
    const pubMatch = /^\/s\/([A-Za-z0-9_-]{6,64})$/.exec(pathname);
    if (pubMatch && request.method === 'GET') {
      const row = await env.DB.prepare(
        "SELECT * FROM bundles WHERE id = ? AND visibility = 'public'"
      )
        .bind(pubMatch[1])
        .first();
      return serveBundleRow(request, env, row);
    }

    // Private capability route: /p/:token
    const privMatch = /^\/p\/([A-Za-z0-9_-]{16,128})$/.exec(pathname);
    if (privMatch && request.method === 'GET') {
      const tokenHash = await sha256Hex(privMatch[1]);
      const row = await env.DB.prepare(
        "SELECT * FROM bundles WHERE token_hash = ? AND visibility = 'private'"
      )
        .bind(tokenHash)
        .first();
      return serveBundleRow(request, env, row);
    }

    return new Response('Not found.', {
      status: 404,
      headers: securityHeaders({ 'Content-Type': 'text/plain; charset=utf-8' })
    });
  },

  async scheduled(_event, env) {
    await purgeExpiredBundles(env);
  }
};

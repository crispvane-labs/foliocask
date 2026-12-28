import test from 'node:test';
import assert from 'node:assert/strict';
import worker, { purgeExpiredBundles } from '../src/index.js';

/**
 * Lightweight in-memory Cloudflare D1 + R2 mocks for deterministic local integration tests.
 */
function createMockEnv() {
  const rows = new Map();
  const r2Store = new Map();

  const DB = {
    _rows: rows,
    prepare(sql) {
      const normalized = sql.replace(/\s+/g, ' ').trim();
      return {
        bind(...args) {
          return {
            async run() {
              if (normalized.startsWith('INSERT INTO bundles')) {
                const [
                  id, owner_hash, visibility, token_hash, e2ee,
                  title, notebook_count, r2_key, created_at, expires_at, max_reads
                ] = args;
                rows.set(id, {
                  id, owner_hash, visibility, token_hash, e2ee,
                  title, notebook_count, r2_key, created_at, expires_at,
                  max_reads, read_count: 0, revoked_at: null
                });
                return { success: true };
              }
              if (normalized.startsWith('UPDATE bundles SET expires_at = ?')) {
                const [expires_at, max_reads, token_hash, id, owner_hash] = args;
                const row = rows.get(id);
                if (row && row.owner_hash === owner_hash) {
                  row.expires_at = expires_at;
                  row.max_reads = max_reads;
                  row.token_hash = token_hash;
                }
                return { success: true };
              }
              if (normalized.startsWith('UPDATE bundles SET revoked_at = ?')) {
                const [revoked_at, id, owner_hash] = args;
                const row = rows.get(id);
                if (row && row.owner_hash === owner_hash) {
                  row.revoked_at = revoked_at;
                  row.token_hash = null;
                }
                return { success: true };
              }
              if (normalized.startsWith('UPDATE bundles SET read_count = read_count + 1')) {
                const row = rows.get(args[0]);
                const capped = normalized.includes('read_count < max_reads') && row && row.max_reads !== null && row.read_count >= row.max_reads;
                if (!row || capped) return { success: true, meta: { changes: 0 } };
                row.read_count += 1;
                return { success: true, meta: { changes: 1 } };
              }
              if (normalized.startsWith('DELETE FROM bundles WHERE id = ?')) {
                rows.delete(args[0]);
                return { success: true };
              }
              throw new Error(`Unhandled SQL run: ${normalized}`);
            },
            async first() {
              if (normalized.includes("visibility = 'public'")) {
                const r = rows.get(args[0]);
                return r && r.visibility === 'public' ? { ...r } : null;
              }
              if (normalized.includes("visibility = 'private'")) {
                for (const r of rows.values()) {
                  if (r.token_hash === args[0] && r.visibility === 'private') return { ...r };
                }
                return null;
              }
              if (normalized.includes('WHERE id = ? AND owner_hash = ?')) {
                const r = rows.get(args[0]);
                return r && r.owner_hash === args[1] ? { ...r } : null;
              }
              throw new Error(`Unhandled SQL first: ${normalized}`);
            },
            async all() {
              if (normalized.includes('WHERE owner_hash = ?')) {
                const list = Array.from(rows.values()).filter((r) => r.owner_hash === args[0]);
                return { results: list.map((r) => ({ ...r })) };
              }
              if (normalized.includes('WHERE revoked_at IS NOT NULL')) {
                const nowIso = args[0];
                const list = Array.from(rows.values()).filter(
                  (r) => r.revoked_at !== null || (r.expires_at !== null && r.expires_at <= nowIso)
                );
                return { results: list.map((r) => ({ ...r })) };
              }
              throw new Error(`Unhandled SQL all: ${normalized}`);
            }
          };
        }
      };
    }
  };

  const BUNDLES = {
    _store: r2Store,
    async put(key, value) {
      r2Store.set(key, String(value));
    },
    async get(key) {
      if (!r2Store.has(key)) return null;
      const val = r2Store.get(key);
      return { text: async () => val };
    },
    async delete(key) {
      r2Store.delete(key);
    }
  };

  return { PUBLIC_ORIGIN: 'https://foliocask.crispvanelabs.com', DB, BUNDLES };
}

const OWNER_TOKEN = 'owner_secret_token_0123456789abcdef0123456789';

test('rejects unauthenticated API requests with 401', async () => {
  const env = createMockEnv();
  const req = new Request('https://foliocask.crispvanelabs.com/api/v1/bundles', { method: 'GET' });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 401);
});

test('Public link creation, HTML/Markdown/JSON negotiation, security headers, and instant 410 revocation', async () => {
  const env = createMockEnv();

  // Create Public bundle (Never Expire)
  const createRes = await worker.fetch(
    new Request('https://foliocask.crispvanelabs.com/api/v1/bundles', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${OWNER_TOKEN}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        visibility: 'public',
        title: 'AI Intelligence Bundle',
        notebookCount: 2,
        expiresAt: null,
        markdown: '# AI Intelligence Bundle\n\nHello AI models.'
      })
    }),
    env
  );
  assert.equal(createRes.status, 201);
  const created = await createRes.json();
  assert.match(created.shareUrl, /^https:\/\/foliocask\.crispvanelabs\.com\/s\/[A-Za-z0-9]{12}$/);

  // Fetch default HTML (for NotebookLM Website source)
  const htmlRes = await worker.fetch(new Request(created.shareUrl), env);
  assert.equal(htmlRes.status, 200);
  assert.match(htmlRes.headers.get('Content-Type'), /text\/html/);
  assert.match(htmlRes.headers.get('X-Robots-Tag'), /noindex/);
  assert.equal(htmlRes.headers.get('Referrer-Policy'), 'no-referrer');
  assert.match(await htmlRes.text(), /AI Intelligence Bundle/);

  // Fetch Markdown (?format=md)
  const mdRes = await worker.fetch(new Request(`${created.shareUrl}?format=md`), env);
  assert.equal(mdRes.status, 200);
  assert.match(mdRes.headers.get('Content-Type'), /text\/markdown/);
  assert.match(await mdRes.text(), /Hello AI models/);

  // Fetch JSON (?format=json)
  const jsonRes = await worker.fetch(new Request(`${created.shareUrl}?format=json`), env);
  assert.equal(jsonRes.status, 200);
  const parsed = await jsonRes.json();
  assert.equal(parsed.title, 'AI Intelligence Bundle');

  // Revoke instantly via DELETE
  const delRes = await worker.fetch(
    new Request(`https://foliocask.crispvanelabs.com/api/v1/bundles/${created.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${OWNER_TOKEN}` }
    }),
    env
  );
  assert.equal(delRes.status, 200);
  assert.equal(env.BUNDLES._store.size, 0);

  // Subsequent fetch returns 410 Gone immediately
  const goneRes = await worker.fetch(new Request(created.shareUrl), env);
  assert.equal(goneRes.status, 410);
});

test('Private capability link hashes token in DB, enforces maxReads, and supports token rotation', async () => {
  const env = createMockEnv();

  const createRes = await worker.fetch(
    new Request('https://foliocask.crispvanelabs.com/api/v1/bundles', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${OWNER_TOKEN}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        visibility: 'private',
        title: 'Private Sandbox Notes',
        notebookCount: 3,
        maxReads: 2,
        markdown: '# Private Sandbox Notes'
      })
    }),
    env
  );
  assert.equal(createRes.status, 201);
  const created = await createRes.json();
  const rawToken = created.shareUrl.split('/p/')[1];
  assert.ok(rawToken.length >= 40);

  // Verify raw token is NOT stored in D1 (only SHA-256 hash)
  const dbRow = env.DB._rows.get(created.id);
  assert.notEqual(dbRow.token_hash, rawToken);
  assert.equal(dbRow.token_hash.length, 64);

  // 1st read succeeds
  assert.equal((await worker.fetch(new Request(created.shareUrl), env)).status, 200);

  // Rotate token via PATCH
  const patchRes = await worker.fetch(
    new Request(`https://foliocask.crispvanelabs.com/api/v1/bundles/${created.id}`, {
      method: 'PATCH',
      headers: {
        Authorization: `Bearer ${OWNER_TOKEN}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ rotateToken: true })
    }),
    env
  );
  assert.equal(patchRes.status, 200);
  const rotated = await patchRes.json();
  assert.notEqual(rotated.shareUrl, created.shareUrl);

  // Old URL now returns 404
  assert.equal((await worker.fetch(new Request(created.shareUrl), env)).status, 404);

  // New URL 2nd read succeeds (hits maxReads=2), 3rd read returns 410 Gone
  assert.equal((await worker.fetch(new Request(rotated.shareUrl), env)).status, 200);
  assert.equal((await worker.fetch(new Request(rotated.shareUrl), env)).status, 410);
});

test('Expired link returns 410 Gone and Cron cleanup purges R2 & D1', async () => {
  const env = createMockEnv();
  const pastIso = '2025-01-01T00:00:00.000Z';

  const createRes = await worker.fetch(
    new Request('https://foliocask.crispvanelabs.com/api/v1/bundles', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${OWNER_TOKEN}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        visibility: 'public',
        title: 'Expired Link',
        expiresAt: pastIso,
        markdown: '# Expired'
      })
    }),
    env
  );
  const created = await createRes.json();

  assert.equal((await worker.fetch(new Request(created.shareUrl), env)).status, 410);

  const purgedCount = await purgeExpiredBundles(env);
  assert.equal(purgedCount, 1);
  assert.equal(env.DB._rows.size, 0);
  assert.equal(env.BUNDLES._store.size, 0);
});

test('Links Management Webpage (/manage & /manage.js) serves strict CSP monochrome UI', async () => {
  const env = createMockEnv();
  const htmlRes = await worker.fetch(new Request('https://foliocask.crispvanelabs.com/manage'), env);
  assert.equal(htmlRes.status, 200);
  assert.match(htmlRes.headers.get('Content-Type'), /text\/html/);
  assert.match(htmlRes.headers.get('Content-Security-Policy'), /script-src 'self'/);
  const html = await htmlRes.text();
  assert.match(html, /Foliocask — Links Management/);
  assert.match(html, /\/manage\.js/);

  const jsRes = await worker.fetch(new Request('https://foliocask.crispvanelabs.com/manage.js'), env);
  assert.equal(jsRes.status, 200);
  assert.match(jsRes.headers.get('Content-Type'), /application\/javascript/);
  assert.match(await jsRes.text(), /DELETE/);
});

// ---- Audit regressions ----

const API = 'https://foliocask.crispvanelabs.com/api/v1/bundles';
const call = (env, method, body, path = '', headers = {}) =>
  worker.fetch(
    new Request(`${API}${path}`, {
      method,
      headers: { Authorization: `Bearer ${OWNER_TOKEN}`, 'Content-Type': 'application/json', ...headers },
      body: typeof body === 'string' ? body : JSON.stringify(body)
    }),
    env
  );
const ENVELOPE = { alg: 'AES-256-GCM', kdf: 'PBKDF2-SHA256', iterations: 310000, salt: 'AAAA', iv: 'AAAA', ciphertext: 'AAAA' };

test('concurrent reads cannot exceed maxReads', async () => {
  const env = createMockEnv();
  const { shareUrl } = await (await call(env, 'POST', { maxReads: 1, markdown: 'x' })).json();
  // Real storage takes time, so every request passes the first check before any read is counted.
  const realGet = env.BUNDLES.get;
  env.BUNDLES.get = async (key) => {
    await new Promise((resolve) => setTimeout(resolve, 20));
    return realGet(key);
  };
  const statuses = await Promise.all(Array.from({ length: 5 }, async () => (await worker.fetch(new Request(shareUrl), env)).status));
  assert.deepEqual(statuses.sort(), [200, 410, 410, 410, 410]);
});

test('JSON bodies that are not objects get 400', async () => {
  const env = createMockEnv();
  const { id } = await (await call(env, 'POST', { markdown: 'x' })).json();
  for (const body of ['null', '[]', '"text"', '5']) {
    assert.equal((await call(env, 'POST', body)).status, 400, `POST ${body}`);
    assert.equal((await call(env, 'PATCH', body, `/${id}`)).status, 400, `PATCH ${body}`);
  }
});

test('maxReads must be a whole number from 1 to 100000 on POST and PATCH', async () => {
  const env = createMockEnv();
  const { id } = await (await call(env, 'POST', { markdown: 'x' })).json();
  for (const maxReads of ['5abc', 1.5, 0, 100001, true]) {
    assert.equal((await call(env, 'POST', { maxReads })).status, 400, `POST ${maxReads}`);
    assert.equal((await call(env, 'PATCH', { maxReads }, `/${id}`)).status, 400, `PATCH ${maxReads}`);
  }
  assert.equal((await call(env, 'PATCH', { maxReads: 7 }, `/${id}`)).status, 200);
});

test('E2EE bundles need ciphertext and never store plaintext', async () => {
  const env = createMockEnv();
  assert.equal((await call(env, 'POST', { e2ee: true, markdown: 'plain secret' })).status, 400);
  const res = await call(env, 'POST', { e2ee: true, markdown: 'plain secret', bundle: { a: 'plain secret' }, ciphertext: ENVELOPE });
  assert.equal(res.status, 201);
  assert.ok(![...env.BUNDLES._store.values()].join('').includes('plain secret'));
});

test('an unreadable stored expiry fails closed', async () => {
  const env = createMockEnv();
  const { id, shareUrl } = await (await call(env, 'POST', { visibility: 'public', markdown: 'x' })).json();
  env.DB._rows.get(id).expires_at = 'garbage';
  assert.equal((await worker.fetch(new Request(shareUrl), env)).status, 410);
});

test('oversized uploads are refused from Content-Length before the body is read', async () => {
  const env = createMockEnv();
  const request = {
    method: 'POST',
    url: API,
    headers: new Headers({ Authorization: `Bearer ${OWNER_TOKEN}`, 'Content-Length': '99999999' }),
    text: async () => assert.fail('body was read')
  };
  assert.equal((await worker.fetch(request, env)).status, 413);
});

test('one failed purge does not stop the rest', async () => {
  const env = createMockEnv();
  const expiresAt = '2025-01-01T00:00:00.000Z';
  const first = await (await call(env, 'POST', { expiresAt })).json();
  await call(env, 'POST', { expiresAt });
  const realDelete = env.BUNDLES.delete;
  env.BUNDLES.delete = async (key) => {
    if (key.includes(first.id)) throw new Error('R2 unavailable');
    return realDelete(key);
  };
  assert.equal(await purgeExpiredBundles(env), 1);
  assert.deepEqual([...env.DB._rows.keys()], [first.id]);
});

test('a failed database insert does not leave the payload behind', async () => {
  const env = createMockEnv();
  env.DB.prepare = () => ({ bind: () => ({ run: async () => { throw new Error('D1 unavailable'); } }) });
  await assert.rejects(call(env, 'POST', { markdown: 'x' }));
  assert.equal(env.BUNDLES._store.size, 0);
});

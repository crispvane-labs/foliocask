import test from 'node:test';
import assert from 'node:assert/strict';
import {
  generateOwnerToken,
  encryptPayloadWithPassphrase,
  decryptPayloadWithPassphrase,
  computeExpiryIso
} from '../src/core/crypto.js';

test('generateOwnerToken produces high-entropy URL-safe 43-char token', () => {
  const t1 = generateOwnerToken();
  const t2 = generateOwnerToken();
  assert.equal(t1.length, 43);
  assert.match(t1, /^[A-Za-z0-9_-]{43}$/);
  assert.notEqual(t1, t2);
});

test('AES-256-GCM passphrase encrypt/decrypt round-trip and tamper/wrong-passphrase rejection', async () => {
  const secretText = '# Private Matryoshka Digest\n\nConfidential synthesis notes.';
  const envelope = await encryptPayloadWithPassphrase(secretText, 'correct-horse-battery');

  assert.equal(envelope.alg, 'AES-256-GCM');
  assert.equal(envelope.kdf, 'PBKDF2-SHA256');
  assert.notEqual(envelope.ciphertext, secretText);

  const decrypted = await decryptPayloadWithPassphrase(envelope, 'correct-horse-battery');
  assert.equal(decrypted, secretText);

  await assert.rejects(() => decryptPayloadWithPassphrase(envelope, 'wrong-passphrase'));
  await assert.rejects(() => encryptPayloadWithPassphrase('abc', 'short'));
});

test('computeExpiryIso handles presets, custom future dates, never, and invalid dates', () => {
  const base = Date.parse('2026-12-27T00:00:00.000Z');
  assert.equal(computeExpiryIso('never', '', base), null);
  assert.equal(computeExpiryIso('1h', '', base), '2026-12-27T01:00:00.000Z');
  assert.equal(computeExpiryIso('24h', '', base), '2026-12-28T00:00:00.000Z');
  assert.equal(computeExpiryIso('7d', '', base), '2027-01-03T00:00:00.000Z');
  assert.equal(
    computeExpiryIso('custom', '2027-06-01T12:00:00.000Z', base),
    '2027-06-01T12:00:00.000Z'
  );
  assert.throws(() => computeExpiryIso('custom', '2020-01-01T00:00:00.000Z', base));
});

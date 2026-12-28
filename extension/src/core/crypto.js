/**
 * Foliocask Client-Side WebCrypto Module
 *
 * - Zero-account 256-bit Owner Token generation
 * - Optional AES-256-GCM E2EE Passphrase encryption/decryption (PBKDF2-SHA256)
 * - API-key-style expiry ISO computation (1h, 24h, 7d, 30d, custom, never)
 */

const PBKDF2_ITERATIONS = 310000;
// Bounds for envelopes read from outside: too few is weak, too many hangs the browser.
const MIN_ITERATIONS = 100000;
const MAX_ITERATIONS = 2000000;

function bytesToBase64Url(bytes) {
  let binary = '';
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function base64UrlToBytes(b64url) {
  const padded = b64url.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((b64url.length + 3) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

/**
 * Generate a 256-bit cryptographically random URL-safe Owner Token (43 chars).
 */
export function generateOwnerToken() {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return bytesToBase64Url(bytes);
}

async function deriveAesKey(passphrase, saltBytes, iterations = PBKDF2_ITERATIONS) {
  const keyMaterial = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(passphrase),
    'PBKDF2',
    false,
    ['deriveKey']
  );
  return crypto.subtle.deriveKey(
    {
      name: 'PBKDF2',
      salt: saltBytes,
      iterations,
      hash: 'SHA-256'
    },
    keyMaterial,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt']
  );
}

/**
 * Encrypt plaintext with a user passphrase using AES-256-GCM.
 */
export async function encryptPayloadWithPassphrase(plaintext, passphrase) {
  if (typeof passphrase !== 'string' || passphrase.length < 8) {
    throw new Error('Passphrase must be at least 8 characters.');
  }
  const salt = new Uint8Array(16);
  const iv = new Uint8Array(12);
  crypto.getRandomValues(salt);
  crypto.getRandomValues(iv);

  const key = await deriveAesKey(passphrase, salt, PBKDF2_ITERATIONS);
  const encoded = new TextEncoder().encode(String(plaintext));
  const cipherBuf = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, encoded);

  return {
    alg: 'AES-256-GCM',
    kdf: 'PBKDF2-SHA256',
    iterations: PBKDF2_ITERATIONS,
    salt: bytesToBase64Url(salt),
    iv: bytesToBase64Url(iv),
    ciphertext: bytesToBase64Url(new Uint8Array(cipherBuf))
  };
}

/**
 * Decrypt an AES-256-GCM envelope with the user passphrase.
 */
export async function decryptPayloadWithPassphrase(envelope, passphrase) {
  const iterations = envelope?.iterations;
  if (
    envelope?.alg !== 'AES-256-GCM' ||
    envelope.kdf !== 'PBKDF2-SHA256' ||
    !Number.isInteger(iterations) ||
    iterations < MIN_ITERATIONS ||
    iterations > MAX_ITERATIONS
  ) {
    throw new Error('Unsupported encrypted envelope.');
  }
  const salt = base64UrlToBytes(envelope.salt);
  const iv = base64UrlToBytes(envelope.iv);
  const ciphertext = base64UrlToBytes(envelope.ciphertext);
  if (salt.length < 16 || salt.length > 64 || iv.length !== 12) {
    throw new Error('Unsupported encrypted envelope.');
  }
  const key = await deriveAesKey(passphrase, salt, iterations);

  const plainBuf = await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, key, ciphertext);
  return new TextDecoder().decode(plainBuf);
}

/**
 * Compute an ISO-8601 expiry timestamp from an API-key-style preset or custom date string.
 * Returns null for "never".
 */
export function computeExpiryIso(preset, customDateStr = '', nowMs = Date.now()) {
  const hourMs = 3600 * 1000;
  switch (preset) {
    case 'never':
      return null;
    case '1h':
      return new Date(nowMs + hourMs).toISOString();
    case '24h':
      return new Date(nowMs + 24 * hourMs).toISOString();
    case '7d':
      return new Date(nowMs + 7 * 24 * hourMs).toISOString();
    case '30d':
      return new Date(nowMs + 30 * 24 * hourMs).toISOString();
    case 'custom': {
      const parsed = Date.parse(customDateStr);
      if (Number.isNaN(parsed) || parsed <= nowMs) {
        throw new Error('Custom expiry date must be a valid future date/time.');
      }
      return new Date(parsed).toISOString();
    }
    default:
      return new Date(nowMs + 24 * hourMs).toISOString();
  }
}

/**
 * WebCrypto Utilities for Cloudflare Workers & Node 20+
 */

const BASE62 = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

export async function sha256Hex(input) {
  const data = new TextEncoder().encode(String(input));
  const digest = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export function generatePublicId(length = 12) {
  let out = '';
  while (out.length < length) {
    const [byte] = crypto.getRandomValues(new Uint8Array(1));
    // 248 = 4 * 62: discarding larger bytes keeps every character equally likely.
    if (byte < 248) out += BASE62[byte % BASE62.length];
  }
  return out;
}

/**
 * Generate a 256-bit cryptographically random URL-safe capability token (43 chars).
 */
export function generatePrivateToken() {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  let binary = '';
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function escapeHtml(str) {
  return String(str ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

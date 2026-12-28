# Security Policy — Foliocask

**Standard Alignment:** OWASP ASVS, OWASP LLM Top 10, Chrome Manifest V3 Strict CSP, and EU Cyber Resilience Act (CRA) Article 14 vulnerability intake readiness.

## Supported Versions

| Version | Supported |
| :--- | :--- |
| `0.1.x` | Yes |

## Security Controls (Audited v0.1.13 Baseline)

1. **macOS Loopback Isolation (`127.0.0.1` Only):**
   - Binds strictly to IPv4 loopback (`127.0.0.1`), enforces loopback-only `Host` header validation (`403` on DNS-rebinding attempts), exact origin CORS allowlisting, buffered `Content-Length` HTTP framing (32 KB header cap, 8 MB body cap, 15 s timeout), and per-session sync token authentication.
   - Local JSON storage (`notebooks.json`, `links.json`) is written atomically with `0600` owner-only permissions and corrupt-file preservation (`*.corrupt-*.json`).
2. **Bounded WebCrypto & CryptoKit AES-256-GCM E2EE:**
   - Enforces `PBKDF2-SHA256` with bounded iteration counts (`100,000–2,000,000`), exact salt/IV length validation, CSPRNG token generation without modulo bias, and `SHA-256` hashed tokens at rest.
3. **Atomic Read Limits & Fail-Closed Expiry:**
   - Gateway read limits are enforced via a single conditional D1 `UPDATE` (preventing concurrent bypass), with compensating R2 deletion on D1 failure and fail-closed expiry on unparseable timestamps.
4. **Chrome Manifest V3 Strict CSP & Sender Isolation:**
   - Zero remotely hosted code, zero `eval`, DOM text/property updates (no untrusted `innerHTML`), and owner token access restricted strictly to extension pages.
5. **Advisory Prompt-Injection Delimiters:**
   - All rendered notebook IDs and fields are sanitized and wrapped in `BEGIN/END UNTRUSTED NOTEBOOK DATA` markers with safe `http`/`https` link filtering. Note that model-level data delimiters are an advisory defense-in-depth layer and do not replace independent tool or credential controls in consuming AI platforms.
6. **Local Pre-Share PII/Secret Scanner:**
   - Scans notebook titles, summaries, notes, sources, tags, and bundle titles locally for API keys, private keys, JWTs, Bearer tokens, emails, phone numbers, and macOS/Linux/Windows home directory paths with one-click redaction.

## Reporting a Vulnerability

Please do **not** open public GitHub issues for security vulnerabilities. Use **GitHub Private Vulnerability Reporting** on the repository or the security contact listed on `https://crispvanelabs.com/foliocask/security`.

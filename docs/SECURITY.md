# Security Policy — Foliocask

**Standard Alignment:** OWASP ASVS, OWASP LLM Top 10, Chrome Manifest V3 Strict CSP, and EU Cyber Resilience Act (CRA) Article 14 vulnerability intake readiness.

## Supported Versions

| Version | Supported |
| :--- | :--- |
| `0.1.x` | Yes |

## Security Controls

1. **Chrome Manifest V3 Strict CSP:** Zero remotely hosted code, zero `eval`, zero inline scripts, and strictly scoped host permissions (`notebooklm.google.com`, `notebook.google.com`, and `foliocask.crispvanelabs.com`).
2. **Hashed Tokens at Rest:** Owner Tokens and 256-bit Private capability tokens are stored in Cloudflare D1 strictly as `SHA-256` digests (`owner_hash`, `token_hash`).
3. **Anti-Prompt-Injection Boundaries:** All Matryoshka Markdown digests wrap untrusted notebook content in escaped `BEGIN/END UNTRUSTED NOTEBOOK DATA` delimiters with a data-only AI preamble.
4. **Local Pre-Share Secret & PII Scanner:** Warns users locally before publishing API keys, private keys, JWTs, emails, phone numbers, or local paths, with one-click redaction.
5. **Security Headers:** All gateway responses enforce `X-Robots-Tag: noindex, nofollow, noarchive`, `Referrer-Policy: no-referrer`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, and `Cache-Control: private, no-store`.

## Reporting a Vulnerability

Please do **not** open public GitHub issues for security vulnerabilities. Use **GitHub Private Vulnerability Reporting** on the repository or the security contact listed on `https://crispvanelabs.com/foliocask/security`. We aim to acknowledge reports within 72 hours.

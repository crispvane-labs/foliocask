# Privacy Policy — Foliocask

**Effective Date:** 29 December 2026  
**Canonical Public Page:** `https://crispvanelabs.com/foliocask/privacy`

## 1. Zero-Account, Local-First Architecture

Foliocask is designed to minimize data collection across both its 100% offline macOS app and its Chrome extension:

- **No User Accounts or Personal Identifiers:** Foliocask does not require sign-up, login, email addresses, names, or analytics cookies.
- **No Background Scraping or Telemetry:** Foliocask never reads your notebooks in the background, never intercepts Google authentication cookies, and never sends telemetry, advertising IDs, or browsing history to any server.
- **macOS Offline Private Storage:** The macOS app stores your synced notebook library and local links exclusively on your Mac inside `~/Library/Application Support/Foliocask` with `0600` owner-only file permissions and automatic corrupt-file backup preservation. Its built-in loopback server binds strictly to `127.0.0.1` so data never leaves your Mac.
- **Volatile Chrome Extension State:** Active tab selection state in the Chrome extension is stored strictly in Chrome's volatile `chrome.storage.session` and is wiped automatically when the tab or browser closes.

## 2. Explicit User-Triggered Actions

- **macOS App (`https://notebook.google.com/` Only):** Notebook titles and links are read from your open browser tab **only** when you explicitly click **`Push all visible notebooks into Foliocask`**.
- **Optional Hosted Gateway (Chrome Extension):** Notebook digests are uploaded **only** when you explicitly select notebooks, review the local Pre-Share PII/Secret scan, grant explicit opt-in consent, and click **Create Bundle Link**. Only `SHA-256` hashes of owner and private capability tokens are stored in D1.
- **Expiry, Revocation & Optional E2EE:** Every link supports configurable expiry (fail-closed on invalid timestamps) and instant revocation returning `HTTP 410 Gone`. When AES-256-GCM E2EE Passphrase Mode is enabled, content is encrypted locally before storage and plaintext is dropped.

## 3. Regulatory Alignment

Foliocask is designed to support compliance with the Australian *Privacy Act 1988 (Cth)* (Australian Privacy Principles), Australian Consumer Law, GDPR/UK GDPR, CCPA/CPRA, and Chrome Web Store Limited Use policies, subject to deployment configuration and independent legal review where required. Foliocask does not perform automated decision-making with legal or significant effects on individuals.

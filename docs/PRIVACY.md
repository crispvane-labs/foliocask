# Privacy Policy — Foliocask

**Effective Date:** 27 December 2026  
**Canonical Public Page:** `https://crispvanelabs.com/foliocask/privacy`

## 1. Zero-Account, Local-First Architecture

Foliocask is designed from the ground up to minimize data collection:

- **No User Accounts or Personal Identifiers:** Foliocask does not require sign-up, login, email addresses, names, or analytics cookies.
- **No Background Scraping or Telemetry:** Foliocask never reads your notebooks in the background, never intercepts Google authentication cookies, and never sends telemetry, advertising IDs, or browsing history to any server.
- **Volatile Local Session State:** Active tab selection state is stored strictly in Chrome's volatile `chrome.storage.session` and is wiped automatically when the tab or browser closes.

## 2. Explicit User-Triggered Bundle Publishing

Notebook titles, visible notes/summaries, and source links are read **only** when you explicitly check notebook boxes, click **Share**, review the local Pre-Share PII/Secret scan, grant explicit opt-in consent, and click **Create Bundle Link**.

- **Gateway Storage:** Selected bundle data is stored in Cloudflare R2 and metadata (including only `SHA-256` hashes of your local Owner Token and any Private link token) is stored in Cloudflare D1.
- **Expiry & Instant Deletion:** Every link supports configurable expiry (1 hour, 24 hours, 7 days, 30 days, custom date, or Never Expire) and instant permanent deletion via the Links Management Webpage (`/manage`), which immediately removes the R2 payload and returns HTTP `410 Gone`.
- **Optional End-to-End Encryption (E2EE):** When E2EE Passphrase Mode is enabled for a Private link, content is encrypted locally in your browser using AES-256-GCM before upload; the gateway stores only ciphertext.

## 3. Compliance & User Rights

Foliocask complies with the Australian *Privacy Act 1988 (Cth)* (including Australian Privacy Principles), Australian Consumer Law, GDPR/UK GDPR, CCPA/CPRA, and Chrome Web Store Limited Use policies. Foliocask does not use automated decision-making (APP 1.7–1.9) with legal or significant effects on individuals.

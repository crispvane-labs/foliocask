# Foliocask (`v0.1.13`)

**Foliocask** is a **100% offline, private, own-use native macOS app** (`macos-app/`) accompanied by a **Chrome Manifest V3 extension** (`extension/`) and optional **Cloudflare Workers edge gateway** (`gateway/`) that bring **Matryoshka nesting** to `https://notebook.google.com/`.

## Components

1. **Native macOS App (`macos-app/` — Swift 6.4 / SwiftUI + AppKit, ARM64):**
   - **100% Offline & Private:** Runs a built-in `Network.framework` (`NWListener`) loopback server strictly bound to `127.0.0.1` (DNS-rebinding `Host` guard, exact loopback/origin CORS, buffered `Content-Length` HTTP parsing, port-busy fallback, `0600` local JSON storage with corrupt-file preservation).
   - **Google Notebook Sync (`https://notebook.google.com/` Only):** Opens `https://notebook.google.com/` in your default macOS browser for native Passkey sign-in and pulls visible notebooks via a single **`Push all visible notebooks into Foliocask`** button.
   - **MIT Libraries Boolean Search & 8-Item Pagination:** Unicode-aware `AND`, `OR`, `NOT`/`-`, `(...)`, `"..."`, `*`, `?`, `#`, `NEAR/n`, `W/n`, `title:`, `source:`, `note:`, `tag:`, `nested:`, `date:`, left-row checkboxes (`Select All` → uncheck unwanted), and bottom `<= 8` results pagination.
   - **Offline Matryoshka Sharing & Links Manager:** Create expirable or Never-Expire `127.0.0.1` links, export self-contained `.md` / `.html` bundles, export your links list as Markdown (**`Export Links`**), decrypt local AES-256-GCM E2EE bundles (**`Links → Decrypt`**), and instantly revoke links (`HTTP 410 Gone`).
   - **Accessible Pure Monochrome UI:** Pure `#000000`/`#FFFFFF` Light, Dark, and Auto modes, `✓ ` active button prefix, alphabetized menu bar, dedicated per-topic Help windows, and persistent multi-monitor window restoration.

2. **Chrome Manifest V3 Extension (`extension/`):**
   - Zero-PII local Boolean search, Shadow DOM overlay + Side Panel fallback with 8-item pagination, local PII/secret scanner & redactor, and Matryoshka digest builder.

3. **Cloudflare Workers Edge Gateway (`gateway/`):**
   - Optional Cloudflare Workers + D1 + R2 gateway with atomic conditional read-limit enforcement, compensating R2 cleanup, strict CSP `/manage` webpage, and Cron purging.

## Running All Automated Tests & Audits

```bash
# macOS Swift XCTest suite
cd macos-app && swift test

# Chrome extension unit tests
cd extension && npm test

# Cloudflare gateway integration tests
cd gateway && npm test

# Unified Zero-PII, MV3 & PNG hygiene audit (works inside or outside Git)
node scripts/audit-zero-pii.mjs
```

## Building the macOS App & DMG Installer

```bash
sh macos-app/Scripts/build-app.sh
sh macos-app/Scripts/build-dmg.sh
```

## Non-Affiliation Notice

Foliocask is an independent project and is not affiliated with, endorsed by, or sponsored by Alphabet Inc., Google LLC, or Apple Inc. See `docs/TRADEMARK_NOTICE.md`.

-- Foliocask Gateway D1 Schema (Zero-Account / Zero-PII)
-- Stores only SHA-256 hashes of Owner Tokens and Private Capability Tokens.

CREATE TABLE IF NOT EXISTS bundles (
  id TEXT PRIMARY KEY,
  owner_hash TEXT NOT NULL,
  visibility TEXT NOT NULL CHECK (visibility IN ('public', 'private')),
  token_hash TEXT UNIQUE,
  e2ee INTEGER NOT NULL DEFAULT 0,
  title TEXT NOT NULL,
  notebook_count INTEGER NOT NULL DEFAULT 0,
  r2_key TEXT NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT,
  max_reads INTEGER,
  read_count INTEGER NOT NULL DEFAULT 0,
  revoked_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_bundles_owner_hash ON bundles(owner_hash);
CREATE INDEX IF NOT EXISTS idx_bundles_token_hash ON bundles(token_hash);
CREATE INDEX IF NOT EXISTS idx_bundles_expires_at ON bundles(expires_at);

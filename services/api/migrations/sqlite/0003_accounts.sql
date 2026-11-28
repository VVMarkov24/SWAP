-- Durable account identities are linked to existing device traders; existing marketplace rows stay in place.
CREATE TABLE accounts (
  id         TEXT PRIMARY KEY,
  trader_id  TEXT NOT NULL UNIQUE REFERENCES traders(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL
);

CREATE TABLE account_identities (
  issuer     TEXT NOT NULL CHECK (length(issuer) BETWEEN 1 AND 512),
  subject    TEXT NOT NULL CHECK (length(subject) BETWEEN 1 AND 512),
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (issuer, subject)
);
CREATE INDEX account_identities_account ON account_identities(account_id);

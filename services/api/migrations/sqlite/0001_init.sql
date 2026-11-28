-- SWAP API initial schema (SQLite dialect). Append-only: never edit once applied; add 0002_*.sql instead.
-- Timestamps are ISO-8601 UTC strings. Booleans are 0/1. JSON columns hold validated JSON text.

CREATE TABLE traders (
  id           TEXT PRIMARY KEY,
  display_name TEXT NOT NULL,
  is_test      INTEGER NOT NULL DEFAULT 0,
  token_hash   TEXT NOT NULL UNIQUE,
  created_at   TEXT NOT NULL
);

CREATE TABLE listings (
  id                    TEXT PRIMARY KEY,
  owner_id              TEXT NOT NULL REFERENCES traders(id),
  status                TEXT NOT NULL CHECK (status IN ('draft','submitted','valuating','needs_more_info','awaiting_owner_approval','published','rejected','reserved','swapped','withdrawn')),
  version               INTEGER NOT NULL DEFAULT 1,
  title                 TEXT NOT NULL,
  category              TEXT NOT NULL,
  description           TEXT NOT NULL,
  brand                 TEXT,
  model                 TEXT,
  purchase_price_amount REAL,
  purchase_price_currency TEXT,
  purchase_date         TEXT,
  usage_months          INTEGER,
  declared_defects      TEXT NOT NULL DEFAULT '[]',
  locale                TEXT,
  market_country        TEXT,
  want_text             TEXT NOT NULL DEFAULT '',
  published_description TEXT,
  current_valuation_id  TEXT,
  value_low             REAL,
  value_high            REAL,
  value_currency        TEXT,
  value_confidence      TEXT,
  created_at            TEXT NOT NULL,
  updated_at            TEXT NOT NULL,
  submitted_at          TEXT,
  published_at          TEXT
);
CREATE INDEX listings_owner ON listings(owner_id);
CREATE INDEX listings_status ON listings(status);

CREATE TABLE media (
  id              TEXT PRIMARY KEY,
  listing_id      TEXT NOT NULL REFERENCES listings(id),
  kind            TEXT NOT NULL CHECK (kind IN ('photo','video','video_frame')),
  mime_type       TEXT NOT NULL,
  path            TEXT NOT NULL,
  size_bytes      INTEGER NOT NULL,
  source_video_id TEXT,
  at_seconds      REAL,
  created_at      TEXT NOT NULL
);
CREATE INDEX media_listing ON media(listing_id);

CREATE TABLE valuations (
  id              TEXT PRIMARY KEY,
  listing_id      TEXT NOT NULL REFERENCES listings(id),
  listing_version INTEGER NOT NULL,
  status          TEXT NOT NULL,
  result_json     TEXT NOT NULL,
  created_at      TEXT NOT NULL
);
CREATE INDEX valuations_listing ON valuations(listing_id);

CREATE TABLE valuation_jobs (
  id              TEXT PRIMARY KEY,
  listing_id      TEXT NOT NULL REFERENCES listings(id),
  listing_version INTEGER NOT NULL,
  status          TEXT NOT NULL CHECK (status IN ('queued','running','done','failed')),
  attempts        INTEGER NOT NULL DEFAULT 0,
  run_after       TEXT NOT NULL,
  last_error      TEXT,
  created_at      TEXT NOT NULL,
  updated_at      TEXT NOT NULL,
  UNIQUE (listing_id, listing_version)
);
CREATE INDEX valuation_jobs_due ON valuation_jobs(status, run_after);

-- Explicit likes: listing_id's owner would accept liked_listing_id, ranked (0 = best).
CREATE TABLE listing_wants (
  listing_id       TEXT NOT NULL REFERENCES listings(id),
  liked_listing_id TEXT NOT NULL REFERENCES listings(id),
  rank             INTEGER NOT NULL,
  PRIMARY KEY (listing_id, liked_listing_id),
  UNIQUE (listing_id, rank)
);
CREATE INDEX listing_wants_liked ON listing_wants(liked_listing_id);

CREATE TABLE offers (
  id                TEXT PRIMARY KEY,
  signature         TEXT NOT NULL,
  status            TEXT NOT NULL CHECK (status IN ('open','confirmed','handover','completed','declined','expired','canceled')),
  size              INTEGER NOT NULL,
  declined_by       TEXT,
  cancel_reason     TEXT,
  max_value_gap     REAL,
  unestimated_legs  INTEGER NOT NULL DEFAULT 0,
  includes_test     INTEGER NOT NULL DEFAULT 0,
  handover_method   TEXT CHECK (handover_method IN ('meetup','delivery')),
  handover_json     TEXT,
  created_at        TEXT NOT NULL,
  expires_at        TEXT NOT NULL,
  confirmed_at      TEXT,
  completed_at      TEXT,
  updated_at        TEXT NOT NULL
);
CREATE INDEX offers_status ON offers(status);
-- At most one live offer per cycle: makes offer generation idempotent under concurrent runs.
CREATE UNIQUE INDEX offers_live_signature ON offers(signature) WHERE status IN ('open','confirmed','handover');

CREATE TABLE offer_participants (
  offer_id           TEXT NOT NULL REFERENCES offers(id),
  trader_id          TEXT NOT NULL REFERENCES traders(id),
  position           INTEGER NOT NULL,
  give_listing_id    TEXT NOT NULL REFERENCES listings(id),
  receive_listing_id TEXT NOT NULL REFERENCES listings(id),
  give_to_id         TEXT NOT NULL REFERENCES traders(id),
  receive_from_id    TEXT NOT NULL REFERENCES traders(id),
  receive_rank       INTEGER NOT NULL,
  value_gap          REAL,
  decision           TEXT NOT NULL DEFAULT 'pending' CHECK (decision IN ('pending','accepted')),
  decided_at         TEXT,
  handover_code      TEXT,
  wrong_attempts     INTEGER NOT NULL DEFAULT 0,
  received_at        TEXT,
  PRIMARY KEY (offer_id, trader_id)
);
CREATE INDEX offer_participants_trader ON offer_participants(trader_id);
CREATE INDEX offer_participants_give ON offer_participants(give_listing_id);

-- Transactional outbox + the data behind GET /me/notifications and the SSE stream.
CREATE TABLE notifications (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  trader_id  TEXT NOT NULL REFERENCES traders(id),
  type       TEXT NOT NULL,
  payload    TEXT NOT NULL,
  created_at TEXT NOT NULL,
  read_at    TEXT,
  pushed_at  TEXT
);
CREATE INDEX notifications_trader ON notifications(trader_id, id);

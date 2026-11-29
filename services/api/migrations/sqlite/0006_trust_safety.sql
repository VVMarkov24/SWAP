CREATE TABLE trader_safety (
  trader_id TEXT PRIMARY KEY REFERENCES traders(id),
  status TEXT NOT NULL CHECK (status IN ('active','suspended','deletion_pending','deleted')),
  updated_at TEXT NOT NULL
);
CREATE TABLE listing_moderation (
  listing_id TEXT PRIMARY KEY REFERENCES listings(id),
  hidden INTEGER NOT NULL CHECK (hidden IN (0,1)),
  updated_at TEXT NOT NULL
);
CREATE TABLE trader_blocks (
  blocker_id TEXT NOT NULL REFERENCES traders(id),
  blocked_id TEXT NOT NULL REFERENCES traders(id),
  created_at TEXT NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);
CREATE INDEX trader_blocks_target ON trader_blocks(blocked_id);
CREATE TABLE safety_reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL REFERENCES traders(id),
  target_type TEXT NOT NULL CHECK (target_type IN ('trader','listing')),
  target_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (reporter_id, target_type, target_id)
);
CREATE TABLE ai_spend (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  day TEXT NOT NULL,
  owner_id TEXT NOT NULL,
  reserved_usd REAL NOT NULL CHECK (reserved_usd >= 0),
  actual_usd REAL CHECK (actual_usd IS NULL OR actual_usd >= 0)
);
CREATE INDEX ai_spend_day ON ai_spend(day, owner_id);
CREATE TABLE deleted_media (
  path TEXT PRIMARY KEY
);
CREATE TABLE account_deletion_requests (
  trader_id TEXT PRIMARY KEY REFERENCES traders(id),
  receipt_hash TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL CHECK (status IN ('pending','completed')),
  requested_at TEXT NOT NULL,
  completed_at TEXT
);

-- Custody evidence stays immutable while parcels can move. Terminal evidence can be
-- removed only by a persisted deletion request involving its participant or author.
DROP TRIGGER custody_events_no_delete;
CREATE TRIGGER custody_events_no_delete BEFORE DELETE ON custody_events
WHEN NOT EXISTS (
  SELECT 1 FROM offers o WHERE o.id = OLD.offer_id
    AND o.status NOT IN ('open','confirmed','handover')
    AND EXISTS (SELECT 1 FROM trader_safety s WHERE s.status = 'deletion_pending'
      AND (s.trader_id = OLD.actor_id OR EXISTS (
        SELECT 1 FROM offer_participants p WHERE p.offer_id = OLD.offer_id AND p.trader_id = s.trader_id
      )))
)
BEGIN SELECT RAISE(ABORT, 'active custody events are append-only; terminal privacy purge requires a deletion request'); END;

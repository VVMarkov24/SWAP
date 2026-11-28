-- Consent/contact details are private to their trader and configured operators.
CREATE TABLE custody_deliveries (
  offer_id TEXT PRIMARY KEY REFERENCES offers(id),
  version INTEGER NOT NULL DEFAULT 0,
  state_json TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE custody_events (
  event_id TEXT PRIMARY KEY,
  offer_id TEXT NOT NULL REFERENCES offers(id),
  actor_id TEXT REFERENCES traders(id),
  type TEXT NOT NULL,
  request_json TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX custody_events_offer ON custody_events(offer_id, created_at);

-- Append-only operational evidence; corrections require a new audited event.
CREATE TRIGGER custody_events_no_update BEFORE UPDATE ON custody_events
BEGIN SELECT RAISE(ABORT, 'custody events are append-only'); END;
CREATE TRIGGER custody_events_no_delete BEFORE DELETE ON custody_events
BEGIN SELECT RAISE(ABORT, 'custody events are append-only'); END;

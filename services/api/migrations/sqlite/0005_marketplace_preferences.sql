CREATE TABLE trader_preferences (
  trader_id TEXT PRIMARY KEY REFERENCES traders(id),
  wants_json TEXT,
  courier_json TEXT,
  cooldown_until TEXT
);

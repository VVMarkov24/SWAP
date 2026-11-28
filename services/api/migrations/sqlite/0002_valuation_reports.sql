CREATE TABLE valuation_reports (
  id                 TEXT PRIMARY KEY,
  listing_id         TEXT NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
  listing_version    INTEGER NOT NULL,
  valuation_id       TEXT NOT NULL REFERENCES valuations(id) ON DELETE CASCADE,
  reporter_id        TEXT NOT NULL REFERENCES traders(id) ON DELETE CASCADE,
  reason             TEXT NOT NULL,
  suggested_amount   REAL,
  suggested_currency TEXT,
  status             TEXT NOT NULL CHECK (status IN ('queued', 'assessed', 'inconclusive')),
  outcome            TEXT CHECK (outcome IS NULL OR outcome IN ('plausible', 'not_supported', 'inconclusive')),
  rationale          TEXT,
  created_at         TEXT NOT NULL,
  assessed_at        TEXT,
  UNIQUE (listing_id, valuation_id, reporter_id)
);
CREATE INDEX valuation_reports_created ON valuation_reports(status, created_at);
CREATE INDEX valuation_reports_listing ON valuation_reports(listing_id, valuation_id);

CREATE TABLE estimate_review_jobs (
  id              TEXT PRIMARY KEY,
  listing_id      TEXT NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
  listing_version INTEGER NOT NULL,
  valuation_id    TEXT NOT NULL REFERENCES valuations(id) ON DELETE CASCADE,
  status          TEXT NOT NULL CHECK (status IN ('queued', 'running', 'done', 'failed')),
  attempts        INTEGER NOT NULL DEFAULT 0,
  run_after       TEXT NOT NULL,
  last_error      TEXT,
  fresh_result_json TEXT,
  review_outcome  TEXT CHECK (review_outcome IS NULL OR review_outcome IN ('plausible', 'not_supported', 'inconclusive')),
  review_rationale TEXT,
  created_at      TEXT NOT NULL,
  updated_at      TEXT NOT NULL,
  UNIQUE (listing_id, valuation_id)
);
CREATE INDEX estimate_review_jobs_due ON estimate_review_jobs(status, run_after);

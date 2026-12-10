-- Colony helper storage. See API.md "What is stored, and for how long".
-- Times: *_at = unix seconds (UTC); last_ask_ms = unix milliseconds (burst guard); day = UTC day number
-- (floor(unix seconds / 86400)). Nothing here holds an answer, an IP address or save data.

-- One row per game install that has asked at least one question.
-- Deleted 30 days after its last question (the purge cron).
CREATE TABLE installs (
  install_id     TEXT PRIMARY KEY,         -- 32 lowercase hex chars, random per install
  first_seen_at  INTEGER NOT NULL,
  last_active_at INTEGER,                  -- time of the last answered question; NULL until the first one
  day            INTEGER NOT NULL,         -- the UTC day day_count belongs to
  day_count      INTEGER NOT NULL DEFAULT 0,
  last_ask_ms    INTEGER NOT NULL DEFAULT 0,
  limit_override INTEGER                   -- approved daily limit (review page), NULL = default
);
CREATE INDEX installs_active ON installs (last_active_at);

-- Questions (never answers). Deleted 30 days after asking.
CREATE TABLE questions (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  install_id TEXT NOT NULL,
  asked_at   INTEGER NOT NULL,
  kind       TEXT NOT NULL CHECK (kind IN ('answer', 'strategy', 'off_topic', 'declined')),
  question   TEXT NOT NULL
);
CREATE INDEX questions_install_time ON questions (install_id, asked_at);
CREATE INDEX questions_time ON questions (asked_at);

-- "Request more" filings. Deleted 30 days after they were made.
CREATE TABLE limit_requests (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  install_id   TEXT NOT NULL,
  requested_at INTEGER NOT NULL,
  day          INTEGER NOT NULL,
  status       TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'denied')),
  decision     TEXT,                       -- 'reset' | 'raise' | 'deny'
  decided_at   INTEGER,
  UNIQUE (install_id, day)                 -- one request per install per UTC day
);
CREATE UNIQUE INDEX limit_requests_one_pending ON limit_requests (install_id) WHERE status = 'pending';
CREATE INDEX limit_requests_time ON limit_requests (requested_at);

-- Daily spend totals (no player data), integer micro-dollars.
CREATE TABLE spend (
  day       INTEGER PRIMARY KEY,
  micro_usd INTEGER NOT NULL DEFAULT 0,
  calls     INTEGER NOT NULL DEFAULT 0
);

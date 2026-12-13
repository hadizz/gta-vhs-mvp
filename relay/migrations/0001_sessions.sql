-- One row per game session (a game started in a browser or desktop app).
-- The game checks in every 30 s; last_seen - started = time played.
CREATE TABLE IF NOT EXISTS sessions (
  sid TEXT PRIMARY KEY,        -- random per session
  pid TEXT NOT NULL,           -- random per browser/device, kept locally (anonymous)
  mode TEXT NOT NULL,          -- solo | online
  device TEXT NOT NULL,        -- desktop | web-desktop | web-mobile
  started INTEGER NOT NULL,    -- ms since epoch
  last_seen INTEGER NOT NULL   -- ms since epoch
);
CREATE INDEX IF NOT EXISTS sessions_started ON sessions (started);
CREATE INDEX IF NOT EXISTS sessions_last_seen ON sessions (last_seen);

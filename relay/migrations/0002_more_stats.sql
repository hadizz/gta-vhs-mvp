-- Gameplay counters per session (cumulative, sent with each check-in) and country.
ALTER TABLE sessions ADD COLUMN country TEXT NOT NULL DEFAULT '';
ALTER TABLE sessions ADD COLUMN shots INTEGER NOT NULL DEFAULT 0;
ALTER TABLE sessions ADD COLUMN kills INTEGER NOT NULL DEFAULT 0;        -- other players wasted
ALTER TABLE sessions ADD COLUMN dummy_kills INTEGER NOT NULL DEFAULT 0;
ALTER TABLE sessions ADD COLUMN deaths INTEGER NOT NULL DEFAULT 0;
ALTER TABLE sessions ADD COLUMN guns INTEGER NOT NULL DEFAULT 0;         -- guns picked up
ALTER TABLE sessions ADD COLUMN meds INTEGER NOT NULL DEFAULT 0;         -- med kits picked up
ALTER TABLE sessions ADD COLUMN cars INTEGER NOT NULL DEFAULT 0;         -- times entered a car
CREATE INDEX IF NOT EXISTS sessions_pid ON sessions (pid, started);

-- Live player count every 5 minutes (cron), for peaks and the 24 h chart.
CREATE TABLE IF NOT EXISTS snapshots (
  ts INTEGER PRIMARY KEY,      -- ms since epoch
  live INTEGER NOT NULL,       -- games checked in during the last 75 s
  online INTEGER NOT NULL      -- players connected to rooms
);

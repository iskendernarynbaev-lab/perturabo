-- Times are milliseconds since 1970 in UTC.

CREATE TABLE agents (
    id         TEXT PRIMARY KEY,
    version    INTEGER NOT NULL,
    paused     INTEGER NOT NULL DEFAULT 0 CHECK (paused IN (0, 1)),
    updated_at INTEGER NOT NULL
) STRICT;

-- Versions are only added, never changed.
CREATE TABLE agent_versions (
    agent_id   TEXT    NOT NULL REFERENCES agents (id) ON DELETE CASCADE,
    number     INTEGER NOT NULL CHECK (number > 0),
    config     TEXT    NOT NULL CHECK (json_valid(config)),
    created_at INTEGER NOT NULL,
    PRIMARY KEY (agent_id, number)
) STRICT, WITHOUT ROWID;

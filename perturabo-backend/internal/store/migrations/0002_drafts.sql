-- An id is either here or in agents: saving a draft as an agent moves it there.
CREATE TABLE drafts (
    id         TEXT PRIMARY KEY,
    draft      TEXT    NOT NULL CHECK (json_valid(draft)),
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
) STRICT;

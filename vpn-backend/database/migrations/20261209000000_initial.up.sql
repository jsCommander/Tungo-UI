-- IF NOT EXISTS adopts the same schema from the original SQLite backend
-- without replacing tables, profile IDs or any persisted data.
CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    endpoint TEXT NOT NULL,
    transport TEXT NOT NULL,
    configuration BLOB NOT NULL,
    identity BLOB NOT NULL UNIQUE,
    position INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS migration_flags (name TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS app_routing (
    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
    settings BLOB NOT NULL
);
CREATE TABLE IF NOT EXISTS app_settings (
    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
    settings BLOB NOT NULL
);
CREATE TABLE IF NOT EXISTS log_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    client_id TEXT UNIQUE,
    time TEXT NOT NULL,
    level TEXT NOT NULL,
    source TEXT NOT NULL,
    component TEXT NOT NULL,
    message TEXT NOT NULL,
    search_text TEXT NOT NULL,
    profile_name TEXT NOT NULL,
    session_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS log_entries_time ON log_entries(time);
CREATE INDEX IF NOT EXISTS log_entries_source_id ON log_entries(source, id);
CREATE TABLE IF NOT EXISTS vpn_sessions (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL,
    profile_name TEXT NOT NULL,
    started_at TEXT NOT NULL,
    ended_at TEXT NOT NULL,
    state TEXT NOT NULL,
    stats BLOB NOT NULL,
    error BLOB
);
CREATE INDEX IF NOT EXISTS vpn_sessions_started ON vpn_sessions(started_at);
PRAGMA user_version = 1;

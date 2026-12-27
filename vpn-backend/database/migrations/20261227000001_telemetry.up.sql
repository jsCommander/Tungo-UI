CREATE TABLE telemetry_delivery (
    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
    enabled INTEGER NOT NULL DEFAULT 0,
    start_id INTEGER NOT NULL DEFAULT 0,
    start_time TEXT NOT NULL DEFAULT '',
    delivered_through_id INTEGER NOT NULL DEFAULT 0,
    report_id TEXT NOT NULL DEFAULT '',
    through_id INTEGER NOT NULL DEFAULT 0,
    payload BLOB
);
INSERT INTO telemetry_delivery(singleton, enabled, start_id, delivered_through_id, start_time)
SELECT 1, 1, coalesce(max(id), 0), coalesce(max(id), 0), strftime('%Y-%m-%dT%H:%M:%fZ','now')
FROM journal_entries;
CREATE INDEX journal_pending_errors ON journal_entries(id) WHERE level = 'error';

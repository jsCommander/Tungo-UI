ALTER TABLE journal_entries ADD COLUMN backend_run_id TEXT NOT NULL DEFAULT '';
ALTER TABLE journal_entries ADD COLUMN request_id TEXT NOT NULL DEFAULT '';
CREATE INDEX journal_entries_backend_run_id ON journal_entries(backend_run_id, id);
CREATE INDEX journal_entries_session_id ON journal_entries(session_id, id);

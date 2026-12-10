DROP INDEX journal_entries_backend_run_id;
DROP INDEX journal_entries_session_id;
ALTER TABLE journal_entries DROP COLUMN request_id;
ALTER TABLE journal_entries DROP COLUMN backend_run_id;

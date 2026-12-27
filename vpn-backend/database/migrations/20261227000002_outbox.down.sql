-- The previous schema cannot represent multiple outstanding reports.
DROP TRIGGER enqueue_journal_error;
DROP TABLE telemetry_outbox;
ALTER TABLE telemetry_delivery ADD COLUMN delivered_through_id INTEGER NOT NULL DEFAULT 0;
ALTER TABLE telemetry_delivery ADD COLUMN report_id TEXT NOT NULL DEFAULT '';
ALTER TABLE telemetry_delivery ADD COLUMN through_id INTEGER NOT NULL DEFAULT 0;
ALTER TABLE telemetry_delivery ADD COLUMN payload BLOB;
UPDATE telemetry_delivery SET delivered_through_id=max(start_id,(SELECT coalesce(max(id),0) FROM journal_entries));
CREATE INDEX journal_pending_errors ON journal_entries(id) WHERE level = 'error';

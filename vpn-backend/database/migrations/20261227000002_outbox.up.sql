CREATE TABLE telemetry_outbox (
    error_id INTEGER PRIMARY KEY,
    report_id TEXT UNIQUE,
    payload BLOB,
    rejected_status INTEGER,
    CHECK ((report_id IS NULL) = (payload IS NULL)),
    CHECK (rejected_status IS NULL OR (payload IS NOT NULL AND rejected_status IN (400,413)))
);
CREATE INDEX telemetry_unprepared ON telemetry_outbox(error_id) WHERE report_id IS NULL;
CREATE INDEX telemetry_ready ON telemetry_outbox(error_id) WHERE report_id IS NOT NULL AND rejected_status IS NULL;

-- Keep the exact bytes of an upload whose acknowledgement may have been lost.
INSERT INTO telemetry_outbox(error_id, report_id, payload)
SELECT through_id, report_id, payload FROM telemetry_delivery WHERE enabled AND report_id <> '';
INSERT INTO telemetry_outbox(error_id)
SELECT j.id FROM journal_entries j CROSS JOIN telemetry_delivery d
WHERE d.enabled AND j.level='error' AND j.id > max(d.delivered_through_id, d.through_id)
  AND julianday(j.time) >= julianday(d.start_time);
DROP INDEX journal_pending_errors;
ALTER TABLE telemetry_delivery DROP COLUMN delivered_through_id;
ALTER TABLE telemetry_delivery DROP COLUMN through_id;
ALTER TABLE telemetry_delivery DROP COLUMN report_id;
ALTER TABLE telemetry_delivery DROP COLUMN payload;

CREATE TRIGGER enqueue_journal_error AFTER INSERT ON journal_entries
WHEN NEW.level='error'
BEGIN
    INSERT INTO telemetry_outbox(error_id)
    SELECT NEW.id FROM telemetry_delivery
    WHERE enabled AND NEW.id > start_id AND julianday(NEW.time) >= julianday(start_time);
END;

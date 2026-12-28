ALTER TABLE telemetry_delivery ADD COLUMN delivered INTEGER NOT NULL DEFAULT 0;
UPDATE telemetry_delivery SET start_id=(SELECT coalesce(max(id),0) FROM journal_entries)
WHERE NOT enabled AND NOT EXISTS (SELECT 1 FROM telemetry_outbox);
DROP TRIGGER enqueue_journal_error;
CREATE TRIGGER enqueue_journal_error AFTER INSERT ON journal_entries
WHEN NEW.level='error'
BEGIN
    INSERT INTO telemetry_outbox(error_id) VALUES(NEW.id);
END;

DROP TRIGGER enqueue_journal_error;
CREATE TRIGGER enqueue_journal_error AFTER INSERT ON journal_entries
WHEN NEW.level='error'
BEGIN
    INSERT INTO telemetry_outbox(error_id)
    SELECT NEW.id FROM telemetry_delivery
    WHERE enabled AND NEW.id > start_id AND julianday(NEW.time) >= julianday(start_time);
END;
ALTER TABLE telemetry_delivery DROP COLUMN delivered;

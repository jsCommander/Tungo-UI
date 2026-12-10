ALTER TABLE journal_entries RENAME TO log_entries;
DROP INDEX journal_entries_time;
DROP INDEX journal_entries_source_id;
CREATE INDEX log_entries_time ON log_entries(time);
CREATE INDEX log_entries_source_id ON log_entries(source, id);

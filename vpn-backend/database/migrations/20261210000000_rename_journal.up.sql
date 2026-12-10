ALTER TABLE log_entries RENAME TO journal_entries;
DROP INDEX log_entries_time;
DROP INDEX log_entries_source_id;
CREATE INDEX journal_entries_time ON journal_entries(time);
CREATE INDEX journal_entries_source_id ON journal_entries(source, id);

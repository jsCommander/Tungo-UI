CREATE INDEX journal_entries_export_order ON journal_entries(julianday(time), id);

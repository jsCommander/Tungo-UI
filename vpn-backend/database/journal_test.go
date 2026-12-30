package database

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"modernc.org/sqlite"
	"tungo-app/vpn-backend/models"
)

func TestJournalRetentionDeadlineWhileWriterIsBusy(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.AppendJournalEntry(models.JournalEntry{
		Time: "2020-01-01T00:00:00Z", Level: "warn", Source: "SERVICE",
	}); err != nil {
		t.Fatal(err)
	}
	writer, err := db.sql.Conn(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	defer writer.Close()
	ctx, cancel := context.WithTimeout(t.Context(), 50*time.Millisecond)
	defer cancel()
	if n, err := db.PruneJournal(ctx, time.Now(), 500); n != 0 || !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("waiting for writer: removed=%d err=%v", n, err)
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	if n, err := db.PruneJournal(t.Context(), time.Now(), 500); n != 1 || err != nil {
		t.Fatalf("retry: removed=%d err=%v", n, err)
	}
}

func TestJournalRetentionPreservesBoundaryAndPreparedReports(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := t.Context()
	cutoff := time.Date(2026, 10, 30, 12, 0, 0, 0, time.UTC)
	for _, offset := range []time.Duration{0, -time.Second, time.Second, -time.Hour} {
		if _, err := db.AppendJournalEntry(models.JournalEntry{
			Time: cutoff.Add(offset).Format(time.RFC3339), Level: "error", Source: "SERVICE",
		}); err != nil {
			t.Fatal(err)
		}
	}
	if err := db.QueueDelivery(ctx, 2, Delivery{ReportID: "retry", Payload: []byte("original")}, nil); err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"1,2,3", "1,3"} {
		if n, err := db.PruneJournal(ctx, cutoff, 1); err != nil || n != 1 {
			t.Fatalf("prune batch: %d, %v", n, err)
		}
		var ids string
		if err := db.sql.QueryRow(`SELECT group_concat(id) FROM (SELECT id FROM journal_entries ORDER BY id)`).Scan(&ids); err != nil || ids != want {
			t.Fatalf("remaining entries %q, want %q: %v", ids, want, err)
		}
	}
	if n, err := db.PruneJournal(ctx, cutoff, 500); err != nil || n != 0 {
		t.Fatalf("repeat cleanup: %d, %v", n, err)
	}
	var jobs, ready int
	if err := db.sql.QueryRow(`SELECT count(*), count(*) FILTER (WHERE report_id='retry' AND payload=?)
		FROM telemetry_outbox`, []byte("original")).Scan(&jobs, &ready); err != nil || jobs != 3 || ready != 1 {
		t.Fatalf("unexpected remaining jobs: %d, ready %d, %v", jobs, ready, err)
	}
}

func TestJournalExportAllowsConcurrentReadAndWrite(t *testing.T) {
	dir := t.TempDir()
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	entry := models.JournalEntry{Time: time.Now().UTC().Format(time.RFC3339Nano), Level: "info", Source: "SERVICE", Message: "before"}
	if _, err := db.AppendJournalEntry(entry); err != nil {
		t.Fatal(err)
	}
	for _, suffix := range []string{"-wal", "-shm"} {
		info, err := os.Stat(filepath.Join(dir, Filename+suffix))
		if err != nil || !privateProfileFile(info) {
			t.Fatalf("unsafe or missing SQLite %s file: %v", suffix, err)
		}
	}
	count := 0
	err = db.WalkJournal(ctx, models.JournalQuery{}, func(row models.JournalEntry) error {
		count++
		if row.Message != "before" {
			return fmt.Errorf("export included a later write")
		}
		entry.Message = "after"
		if _, err := db.AppendJournalEntry(entry); err != nil {
			return err
		}
		// Hold both the export cursor and the sole writer while reading a fresh page.
		writer, err := db.sql.Conn(ctx)
		if err != nil {
			return err
		}
		defer writer.Close()
		page, err := db.QueryJournal(models.JournalQuery{})
		if err != nil || len(page.Entries) != 2 || page.Entries[0].Message != "after" {
			return fmt.Errorf("fresh page missed committed write: %v", err)
		}
		return nil
	})
	if err != nil || count != 1 {
		t.Fatalf("export snapshot: count=%d, error=%v", count, err)
	}
	if _, err := db.readPool.ExecContext(ctx, "DELETE FROM journal_entries"); err == nil {
		t.Fatal("reader accepted a write")
	}
}

func TestJournalReadReason(t *testing.T) {
	if journalReadReason(fmt.Errorf("query: %w", context.DeadlineExceeded)) != "database deadline exceeded" {
		t.Fatal("missing deadline reason")
	}
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	err = db.db.Exec("SELECT * FROM private_fixture").Error
	if err == nil {
		t.Fatal("missing table unexpectedly found")
	}
	if reason := journalReadReason(err); !strings.Contains(reason, "SQLite code 1 ") || !strings.Contains(reason, err.Error()) {
		t.Fatal("expected SQLite code and original error")
	}
}

func TestJournalPageOrderAcrossSourcesAndTimeBounds(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	for i, date := range []string{"2026-01-02", "2026-01-03", "2026-01-01", "2026-01-04"} {
		_, err := db.AppendJournalEntry(models.JournalEntry{Time: date + "T00:00:00Z", Source: []string{"UI", "CORE"}[i%2], Level: "info"})
		if err != nil {
			t.Fatal(err)
		}
	}
	for _, until := range []string{"", "2026-01-04"} {
		query := models.JournalQuery{Sources: []string{"UI", "CORE"}, Until: until, Limit: 2}
		page, err := db.QueryJournal(query)
		last := int64(4)
		if until != "" {
			last--
		}
		if err != nil || len(page.Entries) != 2 || !page.HasMore || page.Entries[0].ID != last || page.NextBeforeID != last-1 {
			t.Fatal("unexpected first page", err)
		}
		query.BeforeID = page.NextBeforeID
		page, err = db.QueryJournal(query)
		if err != nil || len(page.Entries) == 0 || page.Entries[0].ID != last-2 || page.HasMore {
			t.Fatal("unexpected second page", err)
		}
	}
}

func TestCurrentRunIsExactWhileManualRunFilterAcceptsPrefixes(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	for _, id := range []string{"abc", "abcdef"} {
		if _, err := db.AppendJournalEntry(models.JournalEntry{BackendRunID: id, Level: "info", Source: "UI", Message: "ready"}); err != nil {
			t.Fatal(err)
		}
	}
	for period, want := range map[string]int{"run": 1, "all": 2} {
		page, err := db.QueryJournal(models.JournalQuery{Period: period, BackendRunID: "abc"})
		if err != nil || len(page.Entries) != want || page.Entries[want-1].BackendRunID != "abc" {
			t.Fatalf("period %q: got %d entries, want %d: %v", period, len(page.Entries), want, err)
		}
	}
}

func TestJournalKeepsHistoryBeyondTenThousandEntries(t *testing.T) {
	directory := t.TempDir()
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	timestamp := time.Now().UTC().Format(time.RFC3339Nano)
	const seededEntries = 10001
	if err := db.db.WithContext(ctx).Exec(`WITH RECURSIVE seq(id) AS (
		SELECT 1 UNION ALL SELECT id + 1 FROM seq WHERE id < ?
	) INSERT INTO journal_entries
		(id,time,level,source,component,message,search_text,profile_name,session_id)
		SELECT id,?,'info','SERVICE','','fixture','fixture','','' FROM seq`,
		seededEntries, timestamp).Error; err != nil {
		t.Fatal(err)
	}
	saved, err := db.AppendJournalEntry(models.JournalEntry{Time: timestamp, Level: "info", Source: "SERVICE", Message: "latest"})
	if err != nil || saved.ID != seededEntries+1 {
		t.Fatal("append after existing history failed", err)
	}
	var count int64
	if err := db.db.WithContext(ctx).Table("journal_entries").Count(&count).Error; err != nil || count != seededEntries+1 {
		t.Fatal("append unexpectedly removed journal entries", err)
	}
	var oldest int64
	if err := db.db.WithContext(ctx).Table("journal_entries").Select("MIN(id)").Scan(&oldest).Error; err != nil || oldest != 1 {
		t.Fatal("append removed the oldest journal entry", err)
	}
}

func TestLargeFilteredJournalWalkPreservesChronologyWithoutDiskSort(t *testing.T) {
	directory := t.TempDir()
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := schemaMigrator(db.db.WithContext(ctx), schemaMigrations(false)).RollbackLast(); err != nil {
		t.Fatal(err)
	}

	const entries = 5000
	if _, err := db.sql.ExecContext(ctx, `WITH RECURSIVE seq(id) AS (
		SELECT 1 UNION ALL SELECT id + 1 FROM seq WHERE id < ?
	) INSERT INTO journal_entries (time, level, source, component, message, search_text, profile_name, session_id)
		SELECT CASE WHEN id % 2 = 0 THEN '2026-12-19T15:11:00Z' ELSE '2026-12-19T15:11:00.1Z' END,
			'info', 'SERVICE', '', hex(zeroblob(512)), '', '', '' FROM seq`, entries); err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}

	reopened, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer reopened.Close()
	var tempStore int
	if err := reopened.sql.QueryRowContext(ctx, "PRAGMA temp_store").Scan(&tempStore); err != nil || tempStore != 0 {
		t.Fatalf("migration left temporary storage mode at %d, want default; error: %v", tempStore, err)
	}

	count := 0
	if err := reopened.WalkJournal(ctx, models.JournalQuery{Source: "SERVICE"}, func(entry models.JournalEntry) error {
		wantID := 2 * (count + 1)
		if count >= entries/2 {
			wantID = 2*(count-entries/2) + 1
		}
		if entry.ID != int64(wantID) {
			return fmt.Errorf("entry %d has ID %d, want %d", count, entry.ID, wantID)
		}
		count++
		return nil
	}); err != nil || count != entries {
		t.Fatalf("walked %d of %d journal entries: %v", count, entries, err)
	}

	for _, pool := range []*sql.DB{reopened.sql, reopened.readPool} {
		conn, err := pool.Conn(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		var spilled int
		if err := conn.Raw(func(driverConn any) error {
			var err error
			spilled, _, err = driverConn.(sqlite.DBStatus).Status(sqlite.DBStatusTempbufSpill, false)
			return err
		}); err != nil || spilled != 0 {
			t.Fatalf("migration or journal query spilled %d bytes to a temporary file, status error: %v", spilled, err)
		}
	}
}

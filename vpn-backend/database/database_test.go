package database_test

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

func openDB(t *testing.T, dir string) *database.Database {
	t.Helper()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return db
}

func TestSettingsPersistWithOptimisticRevision(t *testing.T) {
	dir := t.TempDir()
	db := openDB(t, dir)
	settings, found, err := db.Settings(models.AppSettings{})
	if err != nil || found {
		t.Fatal("missing row reported as saved settings", err)
	}
	settings.ThemeMode = "dark"
	settings.UIScale = 1
	settings.SelectedProfileID = "stable-id"
	saved, err := db.SaveSettings(settings)
	if err != nil || saved.Revision != 1 {
		t.Fatal("settings not committed", err)
	}
	if _, err := db.SaveSettings(settings); err == nil {
		t.Fatal("stale preferences replaced newer revision")
	}
	db.Close()
	restored, found, err := openDB(t, dir).Settings(models.AppSettings{})
	if err != nil || !found || restored != saved {
		t.Fatal("settings did not survive restart", err)
	}
}

func TestJournalQueriesArePagedFilteredUnicodeAwareAndPersistent(t *testing.T) {
	dir := t.TempDir()
	db := openDB(t, dir)
	for i, source := range []string{"CORE", "SERVICE", "CORE", "UI"} {
		_, err := db.AppendJournalEntry(models.JournalEntry{Time: time.Now().UTC().Format(time.RFC3339Nano), Level: "info", Source: source, Message: "ПОДКЛЮЧЕНИЕ проверено", ClientID: []string{"a", "b", "c", "d"}[i]})
		if err != nil {
			t.Fatal(err)
		}
	}
	query := models.JournalQuery{Limit: 1, Search: "подключение", Source: "CORE"}
	first, err := db.QueryJournal(query)
	if err != nil || len(first.Entries) != 1 || !first.HasMore {
		t.Fatal("incorrect first page", err)
	}
	query.BeforeID = first.NextBeforeID
	second, err := db.QueryJournal(query)
	if err != nil || len(second.Entries) != 1 || second.HasMore || second.Entries[0].ID >= first.Entries[0].ID {
		t.Fatal("cursor skipped or repeated records", err)
	}
	if page, err := db.QueryJournal(models.JournalQuery{Limit: 5000}); err != nil || len(page.Entries) != 4 {
		t.Fatal("5000-entry window unavailable", err)
	}
	if _, err := db.QueryJournal(models.JournalQuery{Limit: models.MaxJournalQueryLimit + 1}); err == nil {
		t.Fatal("unbounded query allowed")
	}
	db.Close()
	reopened := openDB(t, dir)
	page, err := reopened.QueryJournal(models.JournalQuery{})
	if err != nil || len(page.Entries) != 4 {
		t.Fatal("journal did not survive restart", err)
	}
	if err := reopened.ClearJournal(); err != nil {
		t.Fatal(err)
	}
	page, err = openDB(t, dir).QueryJournal(models.JournalQuery{})
	if err != nil || len(page.Entries) != 0 {
		t.Fatal("journal clear did not persist")
	}
}

func TestJournalDeduplicatesClientEventsAndKeepsOldRecords(t *testing.T) {
	db := openDB(t, t.TempDir())
	entry := models.JournalEntry{ClientID: "same-id", Time: time.Now().UTC().Format(time.RFC3339Nano), Level: "info", Source: "UI", Message: "Safe"}
	for range 2 {
		if _, err := db.AppendJournalEntry(entry); err != nil {
			t.Fatal(err)
		}
	}
	entry.ClientID = "older"
	entry.Time = time.Now().UTC().Add(-8 * 24 * time.Hour).Format(time.RFC3339Nano)
	if _, err := db.AppendJournalEntry(entry); err != nil {
		t.Fatal(err)
	}
	page, err := db.QueryJournal(models.JournalQuery{})
	if err != nil || len(page.Entries) != 2 || page.Entries[0].ClientID != "older" || page.Entries[1].ClientID != "same-id" {
		t.Fatal("deduplication or recording old events failed", err)
	}
}

func TestRestartMarksUnfinishedHistoryInterruptedInsteadOfConnected(t *testing.T) {
	dir := t.TempDir()
	db := openDB(t, dir)
	if err := db.SaveSession(models.VPNSessionRecord{ID: "interrupted", ProfileID: "profile", StartedAt: time.Now().UTC().Format(time.RFC3339Nano), State: models.Connected}); err != nil {
		t.Fatal(err)
	}
	db.Close()
	reopened := openDB(t, dir)
	if !reopened.InterruptedOnOpen() {
		t.Fatal("missing interruption on restart")
	}
	history, err := reopened.Sessions(10)
	if err != nil || len(history) != 1 || history[0].State != "interrupted" || history[0].EndedAt == "" {
		t.Fatal("database restored fictional connected state", err)
	}
	reopened.Close()
	if openDB(t, dir).InterruptedOnOpen() {
		t.Fatal("reported the same interruption twice")
	}
}

func TestDatabaseRejectsInsecureFilesSymlinksAndCorruptionWithoutReplacingThem(t *testing.T) {
	for _, kind := range []string{"insecure", "corrupt", "symlink", "directory"} {
		t.Run(kind, func(t *testing.T) {
			dir := t.TempDir()
			path := filepath.Join(dir, database.Filename)
			content := []byte("original fixture")
			switch kind {
			case "insecure":
				if err := os.WriteFile(path, content, 0644); err != nil {
					t.Fatal(err)
				}
			case "corrupt":
				if err := os.WriteFile(path, content, 0600); err != nil {
					t.Fatal(err)
				}
			case "symlink":
				target := filepath.Join(t.TempDir(), "target")
				if err := os.WriteFile(target, content, 0600); err != nil {
					t.Fatal(err)
				}
				if err := os.Symlink(target, path); err != nil {
					t.Fatal(err)
				}
			case "directory":
				if err := os.Mkdir(path, 0700); err != nil {
					t.Fatal(err)
				}
			}
			if db, err := database.Open(dir); err == nil {
				db.Close()
				t.Fatal("unsafe database accepted")
			}
			if kind != "directory" {
				actual, err := os.ReadFile(path)
				if err != nil || !bytes.Equal(content, actual) {
					t.Fatal("original file modified")
				}
			}
		})
	}
	dir := t.TempDir()
	link := filepath.Join(t.TempDir(), "link")
	if err := os.Symlink(dir, link); err != nil {
		t.Fatal(err)
	}
	if _, err := database.Open(link); err == nil {
		t.Fatal("symlink data directory accepted")
	}
}

func TestClosedDatabaseReturnsSafeErrors(t *testing.T) {
	db := openDB(t, t.TempDir())
	db.Close()
	if _, _, err := db.Settings(models.AppSettings{}); err == nil {
		t.Fatal("closed database succeeded")
	} else {
		var safe *models.AppError
		if !errors.As(err, &safe) || safe.Code != "storage" {
			t.Fatal("unsafe database error")
		}
	}
}

func TestJournalModelRoundTripsQuotesAndDoesNotDeduplicateServiceEvents(t *testing.T) {
	db := openDB(t, t.TempDir())
	message := "O'Brien: '); DROP TABLE journal_entries; -- Проверено"
	for range 2 {
		saved, err := db.AppendJournalEntry(models.JournalEntry{
			Time: time.Now().UTC().Format(time.RFC3339Nano), Level: "info",
			Source: "SERVICE", Message: message,
		})
		if err != nil || saved.ID == 0 {
			t.Fatal("service event not stored", err)
		}
	}
	page, err := db.QueryJournal(models.JournalQuery{Search: "O'Brien"})
	if err != nil || len(page.Entries) != 2 {
		t.Fatal("quoted search failed or NULL client IDs were deduplicated", err)
	}
	for _, entry := range page.Entries {
		if entry.Message != message || entry.ClientID != "" {
			t.Fatal("journal model changed stored values")
		}
	}
	page, err = db.QueryJournal(models.JournalQuery{Search: "' OR 1=1 --"})
	if err != nil || len(page.Entries) != 0 {
		t.Fatal("search text was interpreted as SQL", err)
	}
}

func TestSessionModelRoundTripsStatsAndNullableErrors(t *testing.T) {
	db := openDB(t, t.TempDir())
	started := time.Now().UTC().Format(time.RFC3339Nano)
	record := models.VPNSessionRecord{
		ID: "session", ProfileID: "original", ProfileName: "O'Brien",
		StartedAt: started, State: models.Connected,
		Stats: models.VPNConnectionStats{RXBytes: 1<<63 + 7, TXBytes: 42, Elapsed: 1.25},
	}
	if err := db.SaveSession(record); err != nil {
		t.Fatal(err)
	}
	history, err := db.Sessions(10)
	if err != nil || len(history) != 1 || history[0] != record {
		t.Fatal("session model or nil error did not round-trip", err)
	}
	record.EndedAt = time.Now().UTC().Format(time.RFC3339Nano)
	record.State = models.ConnectionError
	record.Error = models.NewError("fixture", "O'Brien: безопасная ошибка")
	update := record
	update.ProfileID, update.ProfileName, update.StartedAt = "replacement", "Changed", "changed"
	if err := db.SaveSession(update); err != nil {
		t.Fatal(err)
	}
	history, err = db.Sessions(10)
	if err != nil || len(history) != 1 {
		t.Fatal("session update failed", err)
	}
	got := history[0]
	if got.ProfileID != record.ProfileID || got.ProfileName != record.ProfileName || got.StartedAt != record.StartedAt {
		t.Fatal("session update rewrote immutable history")
	}
	if got.Stats != record.Stats || got.State != record.State || got.EndedAt != record.EndedAt ||
		got.Error == nil || *got.Error != *record.Error {
		t.Fatal("session JSON values did not round-trip")
	}
}

package journal_test

import (
	"encoding/json"
	"strings"
	"testing"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

func TestJournalPersistsAuditedUIEventsAndDoesNotDuplicateRetries(t *testing.T) {
	dir := t.TempDir()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	logs, err := journal.New(db)
	if err != nil {
		t.Fatal(err)
	}
	event := models.ClientEvent{ID: "ui-1", Code: "app_opened"}
	for range 2 {
		if err := logs.RecordClientEvent(event); err != nil {
			t.Fatal(err)
		}
	}
	entries, revision, failure := logs.Snapshot()
	if len(entries) != 1 || revision != 2 || failure != "" || entries[0].Source != "UI" {
		t.Fatal("retry duplicated event")
	}
	if err := logs.RecordClientEvent(models.ClientEvent{ID: "unsafe", Code: "private-config-do-not-copy"}); err == nil {
		t.Fatal("arbitrary client text accepted")
	}
	db.Close()
	db, err = database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	restored, err := journal.New(db)
	if err != nil {
		t.Fatal(err)
	}
	entries, _, _ = restored.Snapshot()
	if len(entries) != 1 || entries[0].ClientID != "ui-1" {
		t.Fatal("UI event lost on restart")
	}
	raw, _ := json.Marshal(entries)
	if strings.Contains(string(raw), "private-config") {
		t.Fatal("rejected event persisted")
	}
	if err := restored.Clear(); err != nil {
		t.Fatal(err)
	}
	page, err := restored.Query(models.JournalQuery{})
	if err != nil || len(page.Entries) != 0 {
		t.Fatal("clear did not affect database")
	}
}

func TestJournalStorageFailureKeepsBoundedLiveDiagnosticsAndReportsFailure(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	logs, err := journal.New(db)
	if err != nil {
		t.Fatal(err)
	}
	db.Close()
	for range 510 {
		logs.Append(journal.NewEntry("info", "Safe fixture"))
	}
	entries, _, failure := logs.Snapshot()
	if len(entries) != 500 || failure == "" {
		t.Fatal("failed storage silently lost live diagnostics or grew without bound")
	}
	if logs.Clear() == nil {
		t.Fatal("failed clear reported success")
	}
}

package journal_test

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/utils"
)

func TestExportPeriods(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	previousRun, err := journal.New(db)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	previousRun.Append(journal.NewEntry("info", "previous run today"))
	previousRun.Append(models.JournalEntry{Time: utils.UTCTimestamp(now.Add(-48 * time.Hour)), Source: "UI", Level: "warn", Message: "earlier this week"})
	previousRun.Append(models.JournalEntry{Time: utils.UTCTimestamp(now.Add(-8 * 24 * time.Hour)), Source: "CORE", Level: "debug", Message: "older than a week"})
	currentRun, err := journal.New(db)
	if err != nil {
		t.Fatal(err)
	}
	currentRun.Append(journal.NewEntry("error", "current run today"))

	cases := []struct {
		period string
		lines  int
	}{
		{"run", 1},
		{"today", 2},
		{"week", 3},
		{"all", 4},
	}
	for _, tc := range cases {
		t.Run(tc.period, func(t *testing.T) {
			var output strings.Builder
			if err := currentRun.ExportPeriod(context.Background(), tc.period, &output); err != nil {
				t.Fatal(err)
			}
			if text := output.String(); strings.Count(text, "\n") != tc.lines || !strings.Contains(text, "current run today") {
				t.Fatalf("unexpected %s export: %q", tc.period, text)
			}
		})
	}
}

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
	event := models.ClientEvent{ID: "ui-1", Code: "journal_export_open_output_failed", Detail: "java.io.IOException: No space left on device"}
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
	if err := logs.RecordClientEvent(models.ClientEvent{ID: "unexpected-detail", Code: "app_opened", Detail: "private-config-do-not-copy"}); err == nil {
		t.Fatal("arbitrary detail accepted for an unrelated UI event")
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
	if entry := entries[0]; entry.Level != "warn" || entry.Component != "JOURNAL" ||
		entry.Message != "Could not open the journal document for writing: java.io.IOException: No space left on device" {
		t.Fatal("journal export failure lost its safe diagnostic")
	}
	var report strings.Builder
	if err := restored.ExportPeriod(context.Background(), "all", &report); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(report.String(), "java.io.IOException: No space left on device") {
		t.Fatal("the exported journal omitted the original error")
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

func TestUpdateFailureExportsItsCodeAndAuditedReason(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	logs, err := journal.New(db)
	if err != nil {
		t.Fatal(err)
	}
	event := models.ClientEvent{ID: "update-1", Code: "update_install_wrong_version"}
	if err := logs.RecordClientEvent(event); err != nil {
		t.Fatal(err)
	}
	rejected := models.ClientEvent{ID: "update-2", Code: "update_install_rejected",
		Detail: "Android activity result 1, package installer status -7"}
	if err := logs.RecordClientEvent(rejected); err != nil {
		t.Fatal(err)
	}
	rejected.ID = "update-3"
	rejected.Detail = "Private path: /private/update.apk"
	if err := logs.RecordClientEvent(rejected); err == nil {
		t.Fatal("an update event accepted arbitrary diagnostic text")
	}
	var report strings.Builder
	if err := logs.ExportPeriod(t.Context(), "all", &report); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(report.String(), "613_update_install_wrong_version: The APK version name does not match the selected release") {
		t.Fatal("the exported journal omitted the update code or its cause")
	}
	if !strings.Contains(report.String(), "624_update_install_rejected: Android rejected the update installation: Android activity result 1, package installer status -7") {
		t.Fatal("the exported journal omitted the Android installer result")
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

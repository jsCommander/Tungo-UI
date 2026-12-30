package journal_test

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/utils"
)

func TestReportMessage(t *testing.T) {
	for message, want := range map[string]string{
		"VPN timeout · code: 501_connection_timeout · restarting tunnel":  "VPN timeout · code: 501_connection_timeout · restarting tunnel",
		"new failure · code: 999_new_code · retry in 5s":                  "new failure · code: 999_new_code · retry in 5s",
		"read tcp 192.0.2.1:443->[2001:db8::1]:80 failed":                 "read tcp 192.0.2.1:443->[vpn-server]:80 failed",
		"lookup cdn.example.org via fe80::1%eth0":                         "lookup cdn.example.org via fe80::1%eth0",
		"open /home/user/config.json":                                     "open /home/user/config.json",
		"GET https://example.org/a?sig=ok&jwt=ok":                         "GET https://example.org/a?sig=ok&jwt=ok",
		"https://release-assets.githubusercontent.com/a?jwt=a&se=b&sig=c": "https://release-assets.githubusercontent.com/a?jwt=[redacted]&se=b&sig=[redacted]",
		"resume · resume_gap_ms=12345":                                    "resume · resume_gap_ms=12345",
	} {
		entry := models.JournalEntry{Source: "SERVICE", Component: "VPN", Level: "error", Message: message}
		if got := journal.ReportMessage(entry); got != want {
			t.Errorf("ReportMessage(%q) = %q, want %q", message, got, want)
		}
	}
	long := "11:26:58.460 VpnService.establish fs.PathError net.OpError errors.errorString\n" + strings.Repeat("я", 300) + strings.Repeat("x", 80)
	if journal.ReportMessage(models.JournalEntry{Message: long, ProfileName: "a"}) != long {
		t.Fatal("unrelated diagnostic text changed")
	}
	check := models.JournalEntry{Component: "DIAGNOSTICS", Message: `Get "https://cheburcheck.ru/api/v1/check?target=2001%3Adb8%3A%3A1": dial tcp 192.0.2.1:443: timeout`}
	if got := journal.ReportMessage(check); got != `Get "https://cheburcheck.ru/api/v1/check?target=[vpn-server]": dial tcp 192.0.2.1:443: timeout` {
		t.Fatal(got)
	}
	export := models.JournalEntry{Source: "UI", Component: "JOURNAL", Message: "destination=content://documents/export.log · java.io.IOException"}
	if journal.ReportMessage(export) != export.Message {
		t.Fatal("journal destination missing")
	}
}

func TestSourceSearchAndExport(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	logs, err := journal.New(db, "test")
	if err != nil {
		t.Fatal(err)
	}
	power := journal.PlatformEntry("info", "ANDROID", "Screen off")
	power.Origin = "platform_monitor.power"
	logs.Append(power)
	logs.Append(journal.PlatformEntry("info", "ANDROID", "Service started"))
	logs.Append(journal.PlatformEntry("info", "HTTP", "Request received"))
	for search, origin := range map[string]string{
		"SOURCE=platform_monitor.power": "platform_monitor.power",
		"monitor.power":                 "platform_monitor.power",
		"source=service.android":        "service.android",
		"SERVICE.HTTP":                  "service.http",
	} {
		query := models.JournalQuery{Search: search}
		page, err := logs.Query(query)
		if err != nil || len(page.Entries) != 1 || page.Entries[0].Origin != origin || strings.Contains(page.Entries[0].Message, "source=") {
			t.Fatalf("search for %s: %v, %v", search, page.Entries, err)
		}
		var output strings.Builder
		if err := logs.Export(t.Context(), query, &output); err != nil {
			t.Fatal(err)
		}
		if strings.Count(output.String(), " · source=") != 1 || !strings.Contains(output.String(), " · source="+origin) {
			t.Fatalf("wrong source in %q", output.String())
		}
	}
}

func TestLastSessionPeriod(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	logs, err := journal.New(db, "test")
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now().Add(-time.Hour)
	stamp := func(minutes int) string { return utils.UTCTimestamp(start.Add(time.Duration(minutes) * time.Minute)) }
	for i, message := range []string{"before", "connecting", "settings opened", "disconnected", "after"} {
		logs.Append(models.JournalEntry{Time: stamp(i), Source: "UI", Level: "info", Message: message})
	}
	check := func(want ...string) {
		t.Helper()
		page, err := logs.Query(models.JournalQuery{Period: "last_session"})
		if err != nil || len(page.Entries) != len(want) {
			t.Fatalf("last session: %+v, %v", page, err)
		}
		var output strings.Builder
		if err := logs.ExportPeriod(t.Context(), "last_session", &output); err != nil {
			t.Fatal(err)
		}
		body := output.String()
		if strings.Count(body, "\n") != len(want) || (len(want) == 0 && output.Len() != 0) {
			t.Fatalf("unexpected export: %q", output.String())
		}
		for i, message := range want {
			line, rest, _ := strings.Cut(body, "\n")
			if !strings.HasSuffix(line, "] "+message+" · source=ui") || page.Entries[len(want)-1-i].Message != message {
				t.Fatalf("missing %q: %q, %+v", message, line, page.Entries)
			}
			body = rest
		}
	}
	check()
	if err := db.SaveSession(models.VPNSessionRecord{ID: "previous", StartedAt: stamp(-1), EndedAt: stamp(0)}); err != nil {
		t.Fatal(err)
	}
	record := models.VPNSessionRecord{ID: "latest", StartedAt: stamp(1), State: models.Connected}
	if err := db.SaveSession(record); err != nil {
		t.Fatal(err)
	}
	check("connecting", "settings opened", "disconnected", "after")
	record.EndedAt, record.State = stamp(3), models.Disconnected
	if err := db.SaveSession(record); err != nil {
		t.Fatal(err)
	}
	check("connecting", "settings opened", "disconnected")
}

func TestExportPeriods(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	previousRun, err := journal.New(db, "0.4.10")
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	midnight := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location())
	ages := []time.Duration{
		0, 59 * time.Minute, 61 * time.Minute,
		6*time.Hour - time.Minute, 6*time.Hour + time.Minute,
		3*24*time.Hour - time.Minute, 3*24*time.Hour + time.Minute,
		7*24*time.Hour - time.Minute, 7*24*time.Hour + time.Minute,
	}
	previousMessages := make([]string, 0, len(ages))
	previousToday := 0
	for _, age := range ages {
		timestamp := now.Add(-age)
		message := fmt.Sprintf("previous run, age %s", age)
		previousRun.Append(models.JournalEntry{Time: utils.UTCTimestamp(timestamp), Source: "UI", Level: "info", Message: message})
		previousMessages = append(previousMessages, message)
		if !timestamp.Before(midnight) {
			previousToday++
		}
	}
	currentRun, err := journal.New(db, "0.4.11")
	if err != nil {
		t.Fatal(err)
	}
	var empty strings.Builder
	if err := currentRun.ExportPeriod(t.Context(), "run", &empty); err != nil || empty.Len() != 0 {
		t.Fatalf("empty run export: %q, %v", empty.String(), err)
	}
	currentRun.Append(journal.NewEntry("error", "current run today"))

	cases := []struct {
		period        string
		previousCount int
	}{
		{"hour", 2},
		{"run", 0},
		{"six_hours", 4},
		{"today", previousToday},
		{"three_days", 6},
		{"week", 8},
		{"all", len(previousMessages)},
	}
	for _, tc := range cases {
		t.Run(tc.period, func(t *testing.T) {
			page, err := currentRun.Query(models.JournalQuery{Period: tc.period})
			if err != nil || len(page.Entries) != tc.previousCount+1 {
				t.Fatalf("unexpected %s query: %d entries, %v", tc.period, len(page.Entries), err)
			}
			for _, entry := range page.Entries {
				if entry.Message != "current run today" && !slices.Contains(previousMessages[:tc.previousCount], entry.Message) {
					t.Errorf("unexpected entry for %s: %s", tc.period, entry.Message)
				}
			}
			var output strings.Builder
			if err := currentRun.ExportPeriod(context.Background(), tc.period, &output); err != nil {
				t.Fatal(err)
			}
			text := output.String()
			if !strings.Contains(text, "@0.4.11") || strings.Contains(text, "@0.4.10") != (tc.previousCount > 0) {
				t.Fatalf("wrong build for exported runs: %s", text)
			}
			if strings.Count(text, "\n") != tc.previousCount+1 || !strings.Contains(text, "] current run today · source=service\n") {
				t.Fatalf("unexpected %s export: %q", tc.period, text)
			}
			for _, message := range previousMessages[:tc.previousCount] {
				if !strings.Contains(text, "] "+message+" · source=ui\n") {
					t.Errorf("%s export is missing %q", tc.period, message)
				}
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
	logs, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	event := models.ClientEvent{ID: "ui-1", Code: "journal_export_open_output_failed", Detail: "java.io.IOException: No space left on device"}
	for range 2 {
		if err := logs.RecordClientEvent(event); err != nil {
			t.Fatal(err)
		}
	}
	page, err := logs.Query(models.JournalQuery{})
	if err != nil {
		t.Fatal(err)
	}
	entries := page.Entries
	revision, _, failure := logs.Status()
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
	restored, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	page, err = restored.Query(models.JournalQuery{})
	if err != nil {
		t.Fatal(err)
	}
	entries = page.Entries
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
	page, err = restored.Query(models.JournalQuery{})
	if err != nil || len(page.Entries) != 0 {
		t.Fatal("clear did not affect database")
	}
}

func TestUpdateFailureExportsItsCodeAndTrace(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	logs, err := journal.New(db, "development")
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
	rejected.Detail = "Android exception at launch_failed: java.io.IOException: /data/update.apk\n  at Installer.launch(Installer.kt:17)"
	if err := logs.RecordClientEvent(rejected); err != nil {
		t.Fatal(err)
	}
	var report strings.Builder
	if err := logs.ExportPeriod(t.Context(), "all", &report); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(report.String(), "613_update_install_wrong_version: The APK version name does not match the selected release") {
		t.Fatal("the exported journal omitted the update code or its cause")
	}
	if !strings.Contains(report.String(), "java.io.IOException: /data/update.apk   at Installer.launch(Installer.kt:17)") {
		t.Fatal("the exported journal omitted the exception or its trace")
	}
	if !strings.Contains(report.String(), "624_update_install_rejected: Android rejected the update installation: Android activity result 1, package installer status -7") {
		t.Fatal("the exported journal omitted the Android installer result")
	}
}

func TestFailedReadsLogOnceWithoutSearchText(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	logs, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	db.Close()
	query := models.JournalQuery{Period: "today", Limit: 500, Search: "private-search"}
	output, err := os.CreateTemp(t.TempDir(), "stderr")
	if err != nil {
		t.Fatal(err)
	}
	defer output.Close()
	original := os.Stderr
	os.Stderr = output
	defer func() { os.Stderr = original }()
	for range 3 {
		if _, err := logs.Query(query); err == nil {
			t.Fatal("reading closed storage succeeded")
		}
	}
	raw, err := os.ReadFile(output.Name())
	message := string(raw)
	if err != nil || strings.Count(message, "[ERROR] [JOURNAL]") != 1 {
		t.Fatal("repeated read failures should produce one diagnostic", err)
	}
	if !strings.Contains(message, "253_journal_read") || !strings.Contains(message, "period=today") ||
		!strings.Contains(message, "elapsed=") || strings.Contains(message, query.Search) {
		t.Fatal("missing or unsafe read diagnostic")
	}
}

func TestJournalStorageFailureReportsFailure(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	logs, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	db.Close()
	logs.Append(journal.NewEntry("info", "Safe fixture"))
	_, _, failure := logs.Status()
	if failure == "" {
		t.Fatal("failed storage silently lost diagnostics")
	}
	if logs.Clear() == nil {
		t.Fatal("failed clear reported success")
	}
}

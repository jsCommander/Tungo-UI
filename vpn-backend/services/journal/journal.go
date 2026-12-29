// Package journal collects safe application events and maintains a persistent journal.
package journal

import (
	"crypto/rand"
	"errors"
	"fmt"
	"os"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
)

func NewEntry(level, message string) models.JournalEntry {
	return models.JournalEntry{Time: utils.UTCTimestamp(time.Now()), Level: level, Source: "SERVICE", Message: message}
}

func PlatformName() string {
	switch runtime.GOOS {
	case "darwin":
		return "macOS"
	case "windows":
		return "Windows"
	case "linux":
		return "Linux"
	case "android":
		return "Android"
	}
	return runtime.GOOS
}

func PlatformEntry(level, component, message string) models.JournalEntry {
	entry := NewEntry(level, message+" · platform="+PlatformName())
	entry.Component = component
	return entry
}

type Journal struct {
	mu              sync.Mutex
	db              *database.Database
	entries         []models.JournalEntry
	revision        uint64
	reset           uint64
	failure         error
	lastReadFailure string
	runID           string
	errorsReady     chan struct{}
}

func New(db *database.Database, version string) (*Journal, error) {
	page, err := db.QueryJournal(models.JournalQuery{Limit: 500})
	if err != nil {
		return nil, err
	}
	slices.Reverse(page.Entries)
	// Keep the random prefix searchable even if export starts mid-run.
	return &Journal{db: db, entries: page.Entries, revision: 1, runID: rand.Text() + "@" + version, errorsReady: make(chan struct{}, 1)}, nil
}

func (j *Journal) ErrorsReady() <-chan struct{} { return j.errorsReady }

func (j *Journal) signalError(entry models.JournalEntry) {
	if entry.Level == "error" {
		select {
		case j.errorsReady <- struct{}{}:
		default:
		}
	}
}

// Append runs outside the packet path. A storage failure remains visible while
// the bounded in-memory journal continues to work; it never stops VPN cleanup.
func (j *Journal) Append(entry models.JournalEntry) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.appendLocked(entry)
}

func (j *Journal) appendLocked(entry models.JournalEntry) {
	entry.BackendRunID = j.runID
	saved, err := j.db.AppendJournalEntry(entry)
	if err != nil {
		j.recordStorageFailure(err)
	} else {
		if saved.ID == 0 {
			return
		}
		entry = saved
		j.signalError(entry)
	}
	j.remember(entry)
	j.revision++
}

func (j *Journal) RecordDiagnostics(entries ...models.JournalEntry) {
	j.mu.Lock()
	defer j.mu.Unlock()
	for i := range entries {
		entries[i].BackendRunID = j.runID
	}
	if err := j.db.AppendJournalDiagnostics(entries); err != nil {
		j.recordStorageFailure(err)
		for _, entry := range entries {
			j.remember(entry)
		}
	} else {
		for _, entry := range entries {
			j.signalError(entry)
		}
	}
	j.revision++
}

func (j *Journal) remember(entry models.JournalEntry) {
	j.entries = append(j.entries, entry)
	if len(j.entries) > 500 {
		j.entries = j.entries[len(j.entries)-500:]
	}
}

func (j *Journal) Snapshot() ([]models.JournalEntry, uint64, string) {
	j.mu.Lock()
	defer j.mu.Unlock()
	return append([]models.JournalEntry{}, j.entries...), j.revision, j.failureMessage()
}

func (j *Journal) Status() (revision, reset uint64, failure string) {
	j.mu.Lock()
	defer j.mu.Unlock()
	return j.revision, j.reset, j.failureMessage()
}

func (j *Journal) failureMessage() string {
	if j.failure != nil {
		return "Some log entries could not be saved"
	}
	return ""
}

func (j *Journal) recordStorageFailure(err error) {
	firstFailure := j.failure == nil
	j.failure = err
	if firstFailure {
		fmt.Fprintf(os.Stderr, "[%s] [WARN] [JOURNAL] %s\n", utils.UTCTimestamp(time.Now()), j.failureMessage())
	}
}

func (j *Journal) Clear() error {
	j.mu.Lock()
	defer j.mu.Unlock()
	if err := j.db.ClearJournal(); err != nil {
		j.recordStorageFailure(err)
		return err
	}
	j.entries = []models.JournalEntry{}
	j.revision++
	j.reset++
	j.failure = nil
	j.lastReadFailure = ""
	return nil
}

func (j *Journal) Query(query models.JournalQuery) (models.JournalPage, error) {
	j.mu.Lock()
	defer j.mu.Unlock()
	if query.Period != "" {
		if err := j.applyPeriod(&query); err != nil {
			return models.JournalPage{}, err
		}
	}
	start := time.Now()
	page, err := j.db.QueryJournal(query)
	if err != nil {
		var failure *models.AppError
		// Appending increments revision and triggers a viewer refresh. Log
		// each failure once until reads recover to avoid a refresh loop.
		if errors.As(err, &failure) && failure.Code == "journal_read" && j.lastReadFailure != failure.Message {
			j.lastReadFailure = failure.Message
			message := fmt.Sprintf("253_journal_read: %s; elapsed=%d ms, period=%s, limit=%d, search=%t",
				failure.Message, time.Since(start).Milliseconds(), query.Period, query.Limit, query.Search != "")
			entry := NewEntry("error", message)
			entry.Component = "JOURNAL"
			fmt.Fprintf(os.Stderr, "[%s] [ERROR] [JOURNAL] %s\n", entry.Time, message)
			j.appendLocked(entry)
		}
		return page, err
	}
	j.lastReadFailure = ""
	if query.BeforeID == 0 && j.failure != nil {
		for _, entry := range j.entries {
			if entry.ID == 0 {
				page.Unsaved = append(page.Unsaved, entry)
			}
		}
	}
	return page, err
}

var clientID = regexp.MustCompile(`^[a-zA-Z0-9._:-]{1,128}$`)
var engineLocation = regexp.MustCompile(`^type=[0-9] file=[a-zA-Z0-9_]{1,80}\.(gd|cpp|h) line=[0-9]{1,9} function=[a-zA-Z0-9_]{1,80}$`)
var appVersion = regexp.MustCompile(`^version=[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$`)
var updateInstallDetail = regexp.MustCompile(`^Android (exception at (apk_check_failed|settings_failed|uri_failed|launch_failed): [a-zA-Z0-9_$]{1,64}|activity result -?[0-9]{1,10}(, package installer status -?[0-9]{1,10})?)$`)

func (j *Journal) RecordClientEvents(events []models.ClientEvent) error {
	if len(events) > 32 {
		return models.NewError("journal_event", "too many UI events in one batch")
	}
	for _, event := range events {
		if err := j.RecordClientEvent(event); err != nil {
			return err
		}
	}
	return nil
}

// Only known failures and the interface version may carry client diagnostics.
func (j *Journal) RecordClientEvent(event models.ClientEvent) error {
	item, ok := clientEvents[event.Code]
	if !ok || !clientID.MatchString(event.ID) {
		return models.NewError("journal_event", "unknown UI event or invalid event ID")
	}
	entry := NewEntry(item.level, item.message)
	if event.Code == "engine_crash" {
		at, err := time.Parse(time.RFC3339Nano, event.Detail)
		if err != nil || at.After(time.Now()) || at.Year() < 2020 {
			return models.NewError("journal_event", "invalid crash time")
		}
		entry.Time = utils.UTCTimestamp(at)
		event.Detail = ""
	}
	if item.component == "UPDATE" && item.level == "warn" {
		entry.Message = models.PublicErrorCode(event.Code).String() + ": " + entry.Message
	}
	if event.Detail != "" {
		exportDetail := strings.HasPrefix(event.Code, "journal_export_") && len(event.Detail) <= 4096 &&
			!strings.ContainsAny(event.Detail, "\r\n\x00")
		installDetail := strings.HasPrefix(event.Code, "update_install_") && item.level == "warn" &&
			updateInstallDetail.MatchString(event.Detail)
		versionDetail := event.Code == "app_opened" && appVersion.MatchString(event.Detail)
		engineDetail := event.Code == "engine_error" && engineLocation.MatchString(event.Detail)
		if !exportDetail && !installDetail && !versionDetail && !engineDetail {
			return models.NewError("journal_event", "invalid UI diagnostic detail")
		}
		entry.Message += ": " + event.Detail
	}
	entry.ClientID, entry.Source, entry.Component = event.ID, item.source, item.component
	j.Append(entry)
	_, _, failure := j.Status()
	if failure != "" {
		return models.NewError("journal_storage", failure)
	}
	return nil
}

type clientEventText struct{ source, level, component, message string }

var clientEvents = map[string]clientEventText{
	"engine_crash":             {"UI", "error", "GODOT", "Interface process crashed"},
	"engine_error":             {"UI", "error", "GODOT", "Engine error"},
	"profile_import_opened":    {"UI", "info", "PROFILES", "Profile import opened"},
	"theme_system":             {"UI", "info", "APPEARANCE", "System theme selected"},
	"theme_light":              {"UI", "info", "APPEARANCE", "Light theme selected"},
	"theme_dark":               {"UI", "info", "APPEARANCE", "Dark theme selected"},
	"app_opened":               {"UI", "info", "APP", "Interface opened"},
	"tray_unsupported":         {"UI", "info", "APP", "Windows tray indicator unsupported"},
	"tray_retry":               {"UI", "info", "APP", "Retrying Windows tray icon registration"},
	"tray_located":             {"UI", "info", "APP", "Windows reported the tray icon position"},
	"tray_unconfirmed":         {"UI", "info", "APP", "Windows tray icon position unavailable"},
	"window_minimized":         {"UI", "info", "APP", "Close requested; minimized to taskbar"},
	"window_restored":          {"UI", "info", "APP", "Window restored by Windows"},
	"window_show_tray":         {"UI", "info", "APP", "Window restore requested: tray"},
	"window_show_vpn":          {"UI", "info", "APP", "Window restore requested: vpn"},
	"window_show_operation":    {"UI", "info", "APP", "Window restore requested: operation"},
	"app_resumed":              {"UI", "info", "APP", "Interface resumed; VPN state refresh requested"},
	"connect_requested":        {"UI", "info", "CONNECTION", "User requested a connection"},
	"disconnect_requested":     {"UI", "info", "CONNECTION", "User requested disconnection"},
	"profile_file_requested":   {"UI", "info", "PROFILES", "Profile import from file requested"},
	"profile_text_requested":   {"UI", "info", "PROFILES", "Profile import from text requested"},
	"profile_delete_requested": {"UI", "info", "PROFILES", "User confirmed profile deletion"},
	"control_ready":            {"UI", "info", "HTTP", "VPN state received via GET /state"},
	"control_unavailable":      {"UI", "warn", "HTTP", "Could not read VPN state via GET /state"},
	"events_connected":         {"UI", "info", "WEBSOCKET", "VPN event subscription opened via WebSocket /events"},
	"events_unavailable":       {"UI", "warn", "WEBSOCKET", "WebSocket /events unavailable; polling VPN state via GET /state"},
	"command_failed":           {"UI", "error", "COMMAND", "UI command failed or its outcome is unknown"},

	"update_control_failed":               {"UI", "warn", "UPDATE", "The local VPN service did not answer the update request"},
	"update_release_open_failed":          {"UI", "warn", "UPDATE", "Could not open GitHub Releases"},
	"update_store_open_failed":            {"UI", "warn", "UPDATE", "Could not open the update store"},
	"update_version_changed":              {"UI", "warn", "UPDATE", "The update no longer matches the selected version"},
	"update_install_started":              {"UI", "info", "UPDATE", "Opened the Android package installer"},
	"update_install_closed":               {"UI", "info", "UPDATE", "Android package installer closed"},
	"update_install_permission_requested": {"UI", "info", "UPDATE", "Opened Android settings to allow installation"},
	"update_install_permission_denied":    {"UI", "warn", "UPDATE", "The Android update installation permission was not granted"},
	"update_install_unavailable":          {"UI", "warn", "UPDATE", "The platform update installer is unavailable"},
	"update_install_invalid_location":     {"UI", "warn", "UPDATE", "The APK is outside the private update directory"},
	"update_install_apk_missing":          {"UI", "warn", "UPDATE", "The downloaded update file is missing or unreadable"},
	"update_install_file_missing":         {"UI", "warn", "UPDATE", "The downloaded update file is missing"},
	"update_install_apk_unreadable":       {"UI", "warn", "UPDATE", "Android could not read the APK metadata"},
	"update_install_wrong_package":        {"UI", "warn", "UPDATE", "The APK package name does not match the installed app"},
	"update_install_wrong_version":        {"UI", "warn", "UPDATE", "The APK version name does not match the selected release"},
	"update_install_not_newer":            {"UI", "warn", "UPDATE", "The APK version code is not newer than the installed version"},
	"update_install_apk_check_failed":     {"UI", "warn", "UPDATE", "Android could not check the downloaded APK"},
	"update_install_settings_failed":      {"UI", "warn", "UPDATE", "Android could not open the unknown-app installation settings"},
	"update_install_uri_failed":           {"UI", "warn", "UPDATE", "Android could not share the APK with the system installer"},
	"update_install_installer_missing":    {"UI", "warn", "UPDATE", "Android has no activity that can open the APK"},
	"update_install_access_denied":        {"UI", "warn", "UPDATE", "Android denied access during update installation"},
	"update_install_launch_failed":        {"UI", "warn", "UPDATE", "Could not launch the system update installer"},
	"update_install_shutdown_failed":      {"UI", "warn", "UPDATE", "Could not stop the VPN service before launching the installer"},
	"update_install_rejected":             {"UI", "warn", "UPDATE", "Android rejected the update installation"},

	"journal_export_unavailable":        {"UI", "warn", "JOURNAL", "VPN service unavailable for journal export"},
	"journal_export_read_failed":        {"UI", "warn", "JOURNAL", "Could not read the journal export from the VPN service"},
	"journal_export_rejected":           {"UI", "warn", "JOURNAL", "The VPN service rejected the journal export"},
	"journal_export_timeout":            {"UI", "warn", "JOURNAL", "Timed out waiting for the local VPN service to export the journal"},
	"journal_export_picker_failed":      {"UI", "warn", "JOURNAL", "Could not open or complete the Android document picker"},
	"journal_export_no_document":        {"UI", "warn", "JOURNAL", "The Android document picker returned no destination"},
	"journal_export_access_denied":      {"UI", "warn", "JOURNAL", "Android denied access to the selected journal document"},
	"journal_export_open_output_failed": {"UI", "warn", "JOURNAL", "Could not open the journal document for writing"},
	"journal_export_write_failed":       {"UI", "warn", "JOURNAL", "Could not write or flush the journal document"},
	"journal_export_close_failed":       {"UI", "warn", "JOURNAL", "Could not close the journal document after writing"},
	"journal_export_open_input_failed":  {"UI", "warn", "JOURNAL", "Could not reopen the journal document to verify the export"},
	"journal_export_verify_failed":      {"UI", "warn", "JOURNAL", "Could not verify the saved journal document"},

	"page_home":       {"UI", "info", "NAVIGATION", "Opened Home"},
	"page_profiles":   {"UI", "info", "NAVIGATION", "Opened Profiles"},
	"page_settings":   {"UI", "info", "NAVIGATION", "Opened Settings"},
	"page_logs":       {"UI", "info", "NAVIGATION", "Opened Logs"},
	"page_about":      {"UI", "info", "NAVIGATION", "Opened About"},
	"page_appearance": {"UI", "info", "NAVIGATION", "Opened Appearance"},
	"page_routing":    {"UI", "info", "NAVIGATION", "Opened Routing"},
	"page_sound":      {"UI", "info", "NAVIGATION", "Opened Sound"},
}

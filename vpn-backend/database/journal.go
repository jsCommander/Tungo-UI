package database

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"modernc.org/sqlite"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
)

type journalRow struct {
	models.JournalEntry `gorm:"embedded"`
	ClientID            *string
	SearchText          string
}

func (journalRow) TableName() string { return "journal_entries" }

func makeJournalRow(entry models.JournalEntry) journalRow {
	row := journalRow{
		JournalEntry: entry,
		SearchText: strings.ToLower(strings.Join([]string{
			entry.Time, entry.Level, "[" + entry.Source + "/" + entry.Component + "]",
			entry.Source, entry.Component, entry.Message, entry.ProfileName, entry.SessionID,
			entry.BackendRunID, entry.RequestID,
		}, " ")),
	}
	row.ID = 0
	if entry.ClientID != "" {
		row.ClientID = &entry.ClientID
	}
	return row
}

func (d *Database) AppendJournalEntry(entry models.JournalEntry) (models.JournalEntry, error) {
	ctx, cancel := operation()
	defer cancel()
	row := makeJournalRow(entry)
	insert := d.db.WithContext(ctx).Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "client_id"}}, DoNothing: true,
	}).Create(&row)
	if insert.Error != nil {
		return entry, storageError()
	}
	if insert.RowsAffected == 0 {
		return models.JournalEntry{}, nil
	}
	entry.ID = row.ID
	return entry, nil
}

// AppendJournalDiagnostics commits a batch of backend-only diagnostics together.
func (d *Database) AppendJournalDiagnostics(entries []models.JournalEntry) error {
	if len(entries) == 0 {
		return nil
	}
	ctx, cancel := operation()
	defer cancel()
	rows := make([]journalRow, 0, len(entries))
	for _, entry := range entries {
		rows = append(rows, makeJournalRow(entry))
	}
	if err := d.db.WithContext(ctx).CreateInBatches(&rows, 100).Error; err != nil {
		return storageError()
	}
	return nil
}

func (d *Database) QueryJournal(query models.JournalQuery) (models.JournalPage, error) {
	page := models.JournalPage{Entries: []models.JournalEntry{}}
	if query.Limit == 0 {
		query.Limit = 100
	}
	if query.Limit < 1 || query.Limit > models.MaxJournalQueryLimit || query.BeforeID < 0 {
		return page, models.NewError("journal_query", "invalid journal query")
	}
	ctx, cancel := operation()
	defer cancel()
	selectEntries, err := filteredJournal(d.read.WithContext(ctx), query)
	if err != nil {
		return page, err
	}
	// A multi-source IN can make SQLite walk the entire source index and
	// sort matches even for a short page. Keep exact run lookups indexed.
	switch {
	case query.Period == "run" && query.BackendRunID != "":
		selectEntries = selectEntries.Table("journal_entries INDEXED BY journal_entries_backend_run_id")
	case query.From != "" || query.Until != "":
		selectEntries = selectEntries.Table("journal_entries INDEXED BY journal_entries_export_order")
	case len(query.Sources) > 1:
		selectEntries = selectEntries.Table("journal_entries NOT INDEXED")
	}
	selectEntries = selectEntries.Order("id DESC").Limit(query.Limit + 1)
	if query.BeforeID != 0 {
		selectEntries = selectEntries.Where("id < ?", query.BeforeID)
	}
	if err := selectEntries.Scan(&page.Entries).Error; err != nil {
		return page, models.NewError("journal_read", journalReadReason(err))
	}
	if len(page.Entries) > query.Limit {
		page.HasMore = true
		page.Entries = page.Entries[:query.Limit]
	}
	if len(page.Entries) > 0 {
		page.NextBeforeID = page.Entries[len(page.Entries)-1].ID
	}
	return page, nil
}

func journalReadReason(err error) string {
	var failure *sqlite.Error
	switch {
	case errors.Is(err, context.DeadlineExceeded):
		return "database deadline exceeded"
	case errors.Is(err, context.Canceled):
		return "database operation cancelled"
	case errors.As(err, &failure):
		return fmt.Sprintf("SQLite code %d (%s): %v", failure.Code(), sqlite.ErrorCodeString[failure.Code()&255], err)
	default:
		return fmt.Sprintf("database read failed: %v", err)
	}
}

func (d *Database) WalkJournal(ctx context.Context, query models.JournalQuery, visit func(models.JournalEntry) error) error {
	selectEntries, err := filteredJournal(d.read.WithContext(ctx), query)
	if err != nil {
		return err
	}
	// Filtering on a source can otherwise prompt SQLite to choose a different
	// index and materialize an on-disk sort for the entire export.
	rows, err := selectEntries.Table("journal_entries INDEXED BY journal_entries_export_order").
		Order("julianday(time), id").Rows()
	if err != nil {
		return fmt.Errorf("open SQLite journal query: %w", err)
	}
	defer rows.Close()
	for rows.Next() {
		var entry models.JournalEntry
		if err := d.read.ScanRows(rows, &entry); err != nil {
			return fmt.Errorf("scan SQLite journal row: %w", err)
		}
		if err := visit(entry); err != nil {
			return err
		}
	}
	if err := rows.Err(); err != nil {
		return fmt.Errorf("read SQLite journal rows: %w", err)
	}
	return nil
}

func filteredJournal(db *gorm.DB, query models.JournalQuery) (*gorm.DB, error) {
	if len(query.Search) > 256 || len(query.Component) > 64 || len(query.BackendRunID) > 128 || len(query.SessionID) > 128 {
		return nil, models.NewError("journal_query", "invalid journal query")
	}
	if len(query.Sources) > 4 || len(query.Levels) > 4 {
		return nil, models.NewError("journal_query", "too many journal filter values")
	}
	sources := query.Sources
	if sources == nil && query.Source != "" {
		sources = []string{query.Source}
	}
	for _, source := range sources {
		switch source {
		case "CORE", "SERVICE", "UI", "IPC":
		default:
			return nil, models.NewError("journal_query", "unknown journal source")
		}
	}
	levels := query.Levels
	if levels == nil && query.Level != "" {
		levels = []string{query.Level}
	}
	normalizedLevels := make([]string, len(levels))
	for index, value := range levels {
		level := strings.ToLower(value)
		switch level {
		case "debug", "info", "warn", "error":
			normalizedLevels[index] = level
		default:
			return nil, models.NewError("journal_query", "unknown journal level")
		}
	}
	selection := db.Model(&journalRow{}).
		Select("id, COALESCE(client_id, '') AS client_id, time, level, source, component, message, report_message, profile_name, session_id, backend_run_id, request_id")
	if query.Period == "last_session" {
		// UI and platform events can lack a session ID. Include the whole interval.
		latest := db.Table("vpn_sessions").Select("started_at, ended_at").
			Order("julianday(started_at) DESC, rowid DESC").Limit(1)
		selection = selection.Joins(`JOIN (?) AS latest ON julianday(time) >= julianday(latest.started_at)
			AND (latest.ended_at = '' OR julianday(time) <= julianday(latest.ended_at))`, latest)
	}
	if (sources != nil && len(sources) == 0) || (levels != nil && len(levels) == 0) {
		selection = selection.Where("1 = 0")
	}
	if len(sources) > 0 {
		selection = selection.Where("source IN ?", sources)
	}
	if len(normalizedLevels) > 0 {
		selection = selection.Where("LOWER(level) IN ?", normalizedLevels)
	}
	if query.Component != "" {
		selection = selection.Where("LOWER(component) = ?", strings.ToLower(query.Component))
	}
	if query.Period == "run" && query.BackendRunID != "" {
		selection = selection.Where("backend_run_id = ?", query.BackendRunID)
	} else if query.BackendRunID != "" {
		selection = selection.Where("instr(LOWER(backend_run_id), ?) = 1", strings.ToLower(query.BackendRunID))
	}
	if query.SessionID != "" {
		selection = selection.Where("instr(LOWER(session_id), ?) = 1", strings.ToLower(query.SessionID))
	}
	if query.Search != "" {
		search := strings.ToLower(query.Search)
		if strings.HasPrefix(search, "source=") {
			// The rendered origin is derived, including for previously stored rows.
			selection = selection.Where(`instr(search_text, ?) > 0 OR (
				NOT (source = 'SERVICE' AND component IN ('ANDROID','PLATFORM') AND instr(message, ' · source=platform_monitor') > 0)
				AND instr('source=' || lower(source) || CASE WHEN component <> '' THEN '.' || lower(component) ELSE '' END, ?) > 0
			)`, search, search)
		} else {
			selection = selection.Where("instr(search_text, ?) > 0", search)
		}
	}
	from, fromErr := journalTimeBound(query.From)
	until, untilErr := journalTimeBound(query.Until)
	if fromErr != nil || untilErr != nil || (!from.IsZero() && !until.IsZero() && !from.Before(until)) {
		return nil, models.NewError("journal_query", "journal timestamp must be a date or RFC3339")
	}
	if !from.IsZero() {
		selection = selection.Where("julianday(time) >= julianday(?)", utils.UTCTimestamp(from))
	}
	if !until.IsZero() {
		selection = selection.Where("julianday(time) < julianday(?)", utils.UTCTimestamp(until))
	}
	return selection, nil
}

func journalTimeBound(value string) (time.Time, error) {
	switch len(value) {
	case 0:
		return time.Time{}, nil
	case len(time.DateOnly):
		return time.Parse(time.DateOnly, value)
	default:
		return time.Parse(time.RFC3339, value)
	}
}

// PruneJournal removes a bounded batch and only those unprepared jobs whose
// source errors expire with it. Prepared reports are independent of the journal.
func (d *Database) PruneJournal(ctx context.Context, before time.Time, limit int) (int64, error) {
	if limit <= 0 || before.IsZero() {
		return 0, models.NewError("journal_query", "invalid cleanup bounds")
	}
	var removed int64
	err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		expired := tx.Table("journal_entries INDEXED BY journal_entries_export_order").
			Select("id").Where("julianday(time) < julianday(?)", utils.UTCTimestamp(before)).
			Order("julianday(time), id").Limit(limit)
		if err := tx.Exec("DELETE FROM telemetry_outbox WHERE error_id IN (?) AND report_id IS NULL", expired).Error; err != nil {
			return err
		}
		result := tx.Exec("DELETE FROM journal_entries WHERE id IN (?)", expired)
		removed = result.RowsAffected
		return result.Error
	})
	if err != nil {
		return 0, err
	}
	return removed, nil
}

func (d *Database) ClearJournal() error {
	ctx, cancel := operation()
	defer cancel()
	if err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		if err := tx.Exec("DELETE FROM telemetry_outbox").Error; err != nil {
			return err
		}
		if err := tx.Exec("UPDATE telemetry_delivery SET start_time=?", utils.UTCTimestamp(time.Now())).Error; err != nil {
			return err
		}
		return tx.Session(&gorm.Session{AllowGlobalUpdate: true}).Delete(&journalRow{}).Error
	}); err != nil {
		return storageError()
	}
	return nil
}

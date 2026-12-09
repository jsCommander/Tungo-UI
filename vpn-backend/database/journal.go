package database

import (
	"strings"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"tungo-app/vpn-backend/models"
)

const MaxLogEntries = 10000
const LogRetention = 7 * 24 * time.Hour

func now() string { return time.Now().UTC().Format(time.RFC3339Nano) }

type logRow struct {
	models.LogEntry `gorm:"embedded"`
	ClientID        *string
	SearchText      string
}

func (logRow) TableName() string { return "log_entries" }

func (d *Database) AppendLog(entry models.LogEntry) (models.LogEntry, error) {
	ctx, cancel := operation()
	defer cancel()
	row := logRow{
		LogEntry: entry,
		SearchText: strings.ToLower(strings.Join([]string{
			entry.Time, entry.Level, "[" + entry.Source + "/" + entry.Component + "]",
			entry.Source, entry.Component, entry.Message, entry.ProfileName, entry.SessionID,
		}, " ")),
	}
	row.ID = 0
	if entry.ClientID != "" {
		row.ClientID = &entry.ClientID
	}
	err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		insert := tx.Clauses(clause.OnConflict{
			Columns: []clause.Column{{Name: "client_id"}}, DoNothing: true,
		}).Create(&row)
		if insert.Error != nil {
			return insert.Error
		}
		if insert.RowsAffected == 0 {
			return nil
		}
		recent := tx.Model(&logRow{}).Select("id").Order("id DESC").Limit(MaxLogEntries)
		return tx.
			Where("time < ?", time.Now().UTC().Add(-LogRetention).Format(time.RFC3339Nano)).
			Or("id NOT IN (?)", recent).Delete(&logRow{}).Error
	})
	if err != nil {
		return entry, storageError()
	}
	if row.ID == 0 {
		return models.LogEntry{}, nil
	}
	entry.ID = row.ID
	return entry, nil
}

func (d *Database) QueryLogs(query models.LogQuery) (models.LogPage, error) {
	page := models.LogPage{Entries: []models.LogEntry{}}
	if query.Limit == 0 {
		query.Limit = 100
	}
	if query.Limit < 1 || query.Limit > 500 || query.BeforeID < 0 || len(query.Search) > 256 {
		return page, models.NewError("journal_query", "Недопустимый запрос журнала.")
	}
	switch query.Source {
	case "", "CORE", "SERVICE", "UI", "IPC":
	default:
		return page, models.NewError("journal_query", "Неизвестный источник журнала.")
	}
	ctx, cancel := operation()
	defer cancel()
	selectLogs := d.db.WithContext(ctx).Model(&logRow{}).
		Select("id, COALESCE(client_id, '') AS client_id, time, level, source, component, message, profile_name, session_id").
		Where("time >= ?", time.Now().UTC().Add(-LogRetention).Format(time.RFC3339Nano)).
		Order("id DESC").Limit(query.Limit + 1)
	if query.BeforeID != 0 {
		selectLogs = selectLogs.Where("id < ?", query.BeforeID)
	}
	if query.Source != "" {
		selectLogs = selectLogs.Where("source = ?", query.Source)
	}
	if query.Search != "" {
		selectLogs = selectLogs.Where("instr(search_text, ?) > 0", strings.ToLower(query.Search))
	}
	if err := selectLogs.Scan(&page.Entries).Error; err != nil {
		return page, storageError()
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

func (d *Database) ClearLogs() error {
	ctx, cancel := operation()
	defer cancel()
	if err := d.db.WithContext(ctx).Session(&gorm.Session{AllowGlobalUpdate: true}).Delete(&logRow{}).Error; err != nil {
		return storageError()
	}
	return nil
}

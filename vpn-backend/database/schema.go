package database

import (
	_ "embed"
	"time"

	"github.com/go-gormigrate/gormigrate/v2"
	"gorm.io/gorm"
	"tungo-app/vpn-backend/utils"
)

//go:embed migrations/20261209000000_initial.up.sql
var initialSchema string

//go:embed migrations/20261209000000_initial.down.sql
var initialSchemaRollback string

//go:embed migrations/20261210000000_rename_journal.up.sql
var renameJournal string

//go:embed migrations/20261210000000_rename_journal.down.sql
var renameJournalRollback string

//go:embed migrations/20261210000001_journal_context.up.sql
var journalContext string

//go:embed migrations/20261210000001_journal_context.down.sql
var journalContextRollback string

//go:embed migrations/20261210000002_frontend_preferences.up.sql
var previewFrontendPreferences string

const schemaMigrationsTable = "schema_migrations"
const previewFrontendPreferencesID = "20261210000002"

func schemaMigrations() []*gormigrate.Migration {
	return []*gormigrate.Migration{{
		ID:       "20261209000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(initialSchema).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(initialSchemaRollback).Error },
	}, {
		ID:       "20261210000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(renameJournal).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(renameJournalRollback).Error },
	}, {
		ID:       "20261210000001",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(journalContext).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(journalContextRollback).Error },
	}}
}

func schemaMigrator(db *gorm.DB, migrations []*gormigrate.Migration) *gormigrate.Gormigrate {
	return gormigrate.New(db, &gormigrate.Options{
		TableName:                 schemaMigrationsTable,
		UseTransaction:            true,
		ValidateUnknownMigrations: true,
	}, migrations)
}

func (d *Database) initialize() error {
	ctx, cancel := operation()
	defer cancel()
	db := d.db.WithContext(ctx)
	var version int
	if err := db.Raw("PRAGMA user_version").Scan(&version).Error; err != nil || version > 1 {
		return storageError()
	}
	migrations := schemaMigrations()
	if db.Migrator().HasTable(schemaMigrationsTable) {
		var applied int64
		if err := db.Table(schemaMigrationsTable).Where("id = ?", previewFrontendPreferencesID).Count(&applied).Error; err != nil {
			return storageError()
		}
		// A preview moved these preferences out of SQLite. Accept its existing
		// marker without applying that migration to databases that still use them.
		if applied > 0 {
			migrations = append(migrations, &gormigrate.Migration{
				ID:       previewFrontendPreferencesID,
				Migrate:  func(tx *gorm.DB) error { return tx.Exec(previewFrontendPreferences).Error },
				Rollback: func(_ *gorm.DB) error { return nil },
			})
		}
	}
	if err := schemaMigrator(db, migrations).Migrate(); err != nil {
		return storageError()
	}
	// DELETE journaling keeps private data in one database plus a short-lived
	// rollback journal. Its directory and files are owner-only.
	if err := db.Exec("PRAGMA journal_mode=DELETE").Error; err != nil {
		return storageError()
	}
	// A process restart cannot restore a live network session from a DB row.
	if err := db.Table("vpn_sessions").Where("ended_at = ?", "").
		Updates(map[string]any{"state": "interrupted", "ended_at": utils.UTCTimestamp(time.Now())}).Error; err != nil {
		return storageError()
	}
	return nil
}

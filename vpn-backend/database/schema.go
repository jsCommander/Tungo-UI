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

const schemaMigrationsTable = "schema_migrations"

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
	if err := schemaMigrator(db, schemaMigrations()).Migrate(); err != nil {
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

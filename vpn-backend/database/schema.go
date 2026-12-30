package database

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"time"

	"github.com/go-gormigrate/gormigrate/v2"
	"gorm.io/gorm"
	"tungo-app/vpn-backend/models"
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

//go:embed migrations/20261219000000_journal_export_order.up.sql
var journalExportOrder string

//go:embed migrations/20261219000000_journal_export_order.down.sql
var journalExportOrderRollback string

//go:embed migrations/20261227000000_vpn_intent.up.sql
var vpnIntentSchema string

//go:embed migrations/20261227000000_vpn_intent.down.sql
var vpnIntentRollback string

//go:embed migrations/20261227000001_telemetry.up.sql
var telemetrySchema string

//go:embed migrations/20261227000001_telemetry.down.sql
var telemetryRollback string

//go:embed migrations/20261227000002_outbox.up.sql
var outboxSchema string

//go:embed migrations/20261227000002_outbox.down.sql
var outboxRollback string

//go:embed migrations/20261228000000_local_reports.up.sql
var localReportsSchema string

//go:embed migrations/20261228000000_local_reports.down.sql
var localReportsRollback string

//go:embed migrations/20261229000000_report_message.up.sql
var reportMessageSchema string

//go:embed migrations/20261229000000_report_message.down.sql
var reportMessageRollback string

//go:embed migrations/20261230000000_clear_old_debug.up.sql
var clearOldDebug string

//go:embed migrations/20261231000000_journal_origin.up.sql
var journalOriginSchema string

//go:embed migrations/20261231000000_journal_origin.down.sql
var journalOriginRollback string

const schemaMigrationsTable = "schema_migrations"
const previewFrontendPreferencesID = "20261210000002"

func schemaMigrations(includePreview bool) []*gormigrate.Migration {
	migrations := []*gormigrate.Migration{{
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
	// Accept the preview's existing marker without applying its migration to
	// databases that still use these preferences.
	if includePreview {
		migrations = append(migrations, &gormigrate.Migration{
			ID:       previewFrontendPreferencesID,
			Migrate:  func(tx *gorm.DB) error { return tx.Exec(previewFrontendPreferences).Error },
			Rollback: func(_ *gorm.DB) error { return nil },
		})
	}
	return append(migrations, &gormigrate.Migration{
		ID:       "20261219000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(journalExportOrder).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(journalExportOrderRollback).Error },
	}, &gormigrate.Migration{
		ID:       "20261227000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(vpnIntentSchema).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(vpnIntentRollback).Error },
	}, &gormigrate.Migration{
		ID:       "20261227000001",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(telemetrySchema).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(telemetryRollback).Error },
	}, &gormigrate.Migration{
		ID:      "20261227000002",
		Migrate: func(tx *gorm.DB) error { return tx.Exec(outboxSchema).Error },
		Rollback: func(tx *gorm.DB) error {
			var pending int64
			if err := tx.Table("telemetry_outbox").Count(&pending).Error; err != nil {
				return err
			}
			if pending != 0 {
				return errors.New("cannot roll back a non-empty telemetry outbox")
			}
			return tx.Exec(outboxRollback).Error
		},
	}, &gormigrate.Migration{
		ID:       "20261228000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(localReportsSchema).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(localReportsRollback).Error },
	}, &gormigrate.Migration{
		ID:       "20261229000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(reportMessageSchema).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(reportMessageRollback).Error },
	}, &gormigrate.Migration{
		ID:      "20261230000000",
		Migrate: func(tx *gorm.DB) error { return tx.Exec(clearOldDebug).Error },
		// Data-only cleanup. Rolling back the schema cannot restore deleted rows.
		Rollback: func(_ *gorm.DB) error { return nil },
	}, &gormigrate.Migration{
		ID:       "20261231000000",
		Migrate:  func(tx *gorm.DB) error { return tx.Exec(journalOriginSchema).Error },
		Rollback: func(tx *gorm.DB) error { return tx.Exec(journalOriginRollback).Error },
	})
}

func schemaMigrator(db *gorm.DB, migrations []*gormigrate.Migration) *gormigrate.Gormigrate {
	return gormigrate.New(db, &gormigrate.Options{
		TableName:                 schemaMigrationsTable,
		UseTransaction:            true,
		ValidateUnknownMigrations: true,
	}, migrations)
}

func migrateSchema(db *gorm.DB, migrations []*gormigrate.Migration) error {
	return db.Connection(func(conn *gorm.DB) error {
		// Building an index over an existing journal can require a sort.
		// SQLite must be configured on this connection before the transaction.
		if err := conn.Exec("PRAGMA temp_store = MEMORY").Error; err != nil {
			return err
		}
		err := schemaMigrator(conn, migrations).Migrate()
		return errors.Join(err, conn.Exec("PRAGMA temp_store = DEFAULT").Error)
	})
}

func (d *Database) initialize(parent context.Context, progress func(string)) error {
	ctx, cancel := context.WithTimeout(parent, 30*time.Second)
	defer cancel()
	db := d.db.WithContext(ctx)
	var version int
	if err := db.Raw("PRAGMA user_version").Scan(&version).Error; err != nil || version > 1 {
		return storageError()
	}
	var appliedPreview int64
	if db.Migrator().HasTable(schemaMigrationsTable) {
		if err := db.Table(schemaMigrationsTable).Where("id = ?", previewFrontendPreferencesID).Count(&appliedPreview).Error; err != nil {
			return storageError()
		}
	}
	migrations := schemaMigrations(appliedPreview > 0)
	if progress != nil {
		// Gormigrate invokes Migrate only for missing IDs. A schema check
		// on an up-to-date database must not announce an upgrade.
		announced := false
		for _, migration := range migrations {
			apply := migration.Migrate
			migration.Migrate = func(tx *gorm.DB) error {
				if !announced {
					progress("migrating")
					announced = true
				}
				return apply(tx)
			}
		}
	}
	if err := migrateSchema(db, migrations); err != nil {
		return storageError()
	}
	if progress != nil {
		progress("loading")
	}
	// WAL lets the writer commit while a reader still holds an older snapshot.
	var mode string
	if err := db.Raw("PRAGMA journal_mode=WAL").Row().Scan(&mode); err != nil || mode != "wal" {
		return storageError()
	}
	// Consume the request atomically with marking the old session interrupted.
	// A crash during recovery must not start another recovery on the next boot.
	if err := db.Transaction(func(tx *gorm.DB) error {
		// Earlier builds enabled the outbox even without a saved preference.
		// Reconcile it before the first journal write and keep explicit choices.
		var prefs settingsRow
		if err := tx.Table("app_settings").Where("singleton = ?", 1).Find(&prefs).Error; err != nil {
			return err
		}
		var settings models.AppSettings
		if len(prefs.Settings) > 0 && json.Unmarshal(prefs.Settings, &settings) != nil {
			return storageError()
		}
		var enabled bool
		if err := tx.Raw("SELECT enabled FROM telemetry_delivery WHERE singleton=1").Row().Scan(&enabled); err != nil {
			return err
		}
		if enabled != settings.TelemetryEnabled() {
			if err := setDelivery(tx, settings.TelemetryEnabled()); err != nil {
				return err
			}
		}
		var intent struct{ ProfileID string }
		if err := tx.Table("vpn_intent").Select("profile_id").
			Where("vpn_requested = 1 AND profile_id IN (?)",
				tx.Table("vpn_sessions").Select("profile_id").Where("ended_at = ?", "")).
			Find(&intent).Error; err != nil {
			return err
		}
		d.recoveryProfileID = intent.ProfileID
		if err := clearVPNRequest(tx); err != nil {
			return err
		}
		result := tx.Table("vpn_sessions").Where("ended_at = ?", "").
			Updates(map[string]any{"state": "interrupted", "ended_at": utils.UTCTimestamp(time.Now())})
		d.interruptedOnOpen = result.RowsAffected > 0
		return result.Error
	}); err != nil {
		return storageError()
	}
	return nil
}

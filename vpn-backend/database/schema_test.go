package database

import (
	"context"
	"crypto/ecdh"
	"database/sql"
	"encoding/base64"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/go-gormigrate/gormigrate/v2"
	"gorm.io/gorm"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
)

func schemaTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	handle, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "schema.db"))
	if err != nil {
		t.Fatal(err)
	}
	handle.SetMaxOpenConns(1)
	handle.SetMaxIdleConns(1)
	db, err := openORM(handle)
	if err != nil {
		handle.Close()
		t.Fatal(err)
	}
	t.Cleanup(func() { handle.Close() })
	return db
}

func TestStartupReportsOnlyPendingMigrations(t *testing.T) {
	dir := t.TempDir()
	for _, want := range [][]string{{"opening", "migrating", "loading"}, {"opening", "loading"}} {
		var stages []string
		db, err := OpenWithProgress(t.Context(), dir, func(stage string) { stages = append(stages, stage) })
		if err != nil {
			t.Fatal(err)
		}
		if err := db.Close(); err != nil {
			t.Fatal(err)
		}
		if !slices.Equal(stages, want) {
			t.Fatalf("startup stages %v, want %v", stages, want)
		}
	}
}

func TestSchemaMigrationsApplyOnceAndRollback(t *testing.T) {
	db := schemaTestDB(t)
	migrator := schemaMigrator(db, schemaMigrations(false))
	if err := migrator.MigrateTo("20261209000000"); err != nil {
		t.Fatal("migrate to previous schema", err)
	}
	timestamp := utils.UTCTimestamp(time.Now())
	if err := db.Exec(`INSERT INTO log_entries
		(id, client_id, time, level, source, component, message, search_text, profile_name, session_id)
		VALUES (42, 'existing-event', ?, 'info', 'UI', 'APP', 'Preserved', 'preserved', '', ''),
		       (99, NULL, ?, 'info', 'UI', 'APP', 'Removed', 'removed', '', '');
		DELETE FROM log_entries WHERE id = 99`, timestamp, timestamp).Error; err != nil {
		t.Fatal(err)
	}
	if err := migrator.Migrate(); err != nil {
		t.Fatal("migrate", err)
	}
	var count int64
	if err := db.Table(schemaMigrationsTable).Count(&count).Error; err != nil || count != 11 {
		t.Fatal("migration status was not recorded exactly once", err)
	}
	if db.Migrator().HasTable("log_entries") ||
		!db.Migrator().HasIndex(&journalRow{}, "journal_entries_time") ||
		!db.Migrator().HasIndex(&journalRow{}, "journal_entries_source_id") {
		t.Fatal("journal table or indexes were not renamed")
	}
	journalDB := &Database{db: db, read: db}
	page, err := journalDB.QueryJournal(models.JournalQuery{Search: "preserved"})
	if err != nil || len(page.Entries) != 1 || page.Entries[0].ID != 42 || page.Entries[0].ClientID != "existing-event" {
		t.Fatal("journal entry was not preserved", err)
	}
	entry, err := journalDB.AppendJournalEntry(models.JournalEntry{Time: timestamp, Source: "UI", Message: "New entry"})
	if err != nil || entry.ID != 100 {
		t.Fatal("journal ID sequence was not preserved", entry.ID, err)
	}
	if err := migrator.Migrate(); err != nil {
		t.Fatal("applied schema ran again", err)
	}
	if err := db.Table(schemaMigrationsTable).Count(&count).Error; err != nil || count != 11 {
		t.Fatal("reopening duplicated migration status", err)
	}
	if err := migrator.RollbackLast(); err != nil || db.Migrator().HasColumn("journal_entries", "origin") {
		t.Fatal("journal origin rollback failed", err)
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal("rollback debug cleanup marker", err)
	}
	if err := migrator.RollbackLast(); err != nil || db.Migrator().HasColumn("journal_entries", "report_message") {
		t.Fatal("rollback report message", err)
	}
	if err := migrator.RollbackLast(); err != nil || db.Migrator().HasColumn("telemetry_delivery", "delivered") {
		t.Fatal("rollback local reports", err)
	}
	if err := migrator.RollbackLast(); err != nil || db.Migrator().HasTable("telemetry_outbox") {
		t.Fatal("rollback outbox", err)
	}
	if err := migrator.RollbackLast(); err != nil || db.Migrator().HasTable("telemetry_delivery") {
		t.Fatal("rollback telemetry", err)
	}
	if err := migrator.RollbackLast(); err != nil || db.Migrator().HasTable("vpn_intent") {
		t.Fatal("rollback VPN intent", err)
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal("rollback journal export index", err)
	}
	if db.Migrator().HasIndex(&journalRow{}, "journal_entries_export_order") {
		t.Fatal("rollback left the journal export index behind")
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal("rollback journal context", err)
	}
	if db.Migrator().HasColumn(&journalRow{}, "backend_run_id") {
		t.Fatal("rollback left backend run metadata behind")
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal("rollback journal rename", err)
	}
	if db.Migrator().HasTable("journal_entries") ||
		!db.Migrator().HasIndex("log_entries", "log_entries_time") ||
		!db.Migrator().HasIndex("log_entries", "log_entries_source_id") {
		t.Fatal("rollback did not restore the journal table and indexes")
	}
	if err := db.Table("log_entries").Where("id IN ?", []int64{42, 100}).Count(&count).Error; err != nil || count != 2 {
		t.Fatal("rollback did not preserve both journal entries", err)
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal("rollback initial schema", err)
	}
	if db.Migrator().HasTable("profiles") {
		t.Fatal("schema rollback left application tables behind")
	}
	if err := db.Table(schemaMigrationsTable).Count(&count).Error; err != nil || count != 0 {
		t.Fatal("rollback left an applied marker", err)
	}
	if err := migrator.Migrate(); err != nil {
		t.Fatal("reapply", err)
	}
}

func TestDebugCleanupOnlyDeletesPreUpgradeDebugEntries(t *testing.T) {
	db := schemaTestDB(t)
	m := schemaMigrator(db, schemaMigrations(false))
	if err := m.MigrateTo("20261229000000"); err != nil {
		t.Fatal(err)
	}
	if err := db.Exec(`INSERT INTO journal_entries
		(time, level, source, component, message, search_text, profile_name, session_id)
		VALUES ('2026-12-29T10:00:00Z', 'debug', 'SERVICE', 'STATS', 'VPN stats: RX 42 B', '', '', ''),
		       ('2026-12-29T10:00:01Z', 'info', 'SERVICE', 'VPN', 'Connected', '', '', ''),
		       ('2026-12-29T10:00:02Z', 'warn', 'SERVICE', 'STATS', 'Warning', '', '', ''),
		       ('2026-12-29T10:00:03Z', 'error', 'SERVICE', 'VPN', 'Failure', '', '', ''),
		       ('2026-12-29T10:00:04Z', 'DEBUG', 'UI', 'HTTP', 'Request', '', '', '')`).Error; err != nil {
		t.Fatal(err)
	}
	if err := m.Migrate(); err != nil {
		t.Fatal(err)
	}
	journal := &Database{db: db, read: db}
	page, err := journal.QueryJournal(models.JournalQuery{Search: "service.vpn"})
	if err != nil || len(page.Entries) != 2 || page.Entries[0].Origin != "service.vpn" {
		t.Fatal("pre-upgrade entries lost their searchable source", err)
	}
	entry, err := journal.AppendJournalEntry(models.JournalEntry{
		Time: utils.UTCTimestamp(time.Now()), Level: "debug", Source: "UI", Message: "New debug event",
	})
	if err != nil || entry.ID != 6 {
		t.Fatal("journal sequence changed", entry.ID, err)
	}
	if err := m.Migrate(); err != nil {
		t.Fatal(err)
	}
	var ids string
	if err := db.Raw(`SELECT group_concat(id) FROM (SELECT id FROM journal_entries ORDER BY id)`).Row().Scan(&ids); err != nil || ids != "2,3,4,6" {
		t.Fatal("unexpected journal after reopening", ids, err)
	}
	var queued int64
	if err := db.Raw(`SELECT error_id FROM telemetry_outbox`).Row().Scan(&queued); err != nil || queued != 4 {
		t.Fatal("pending error report lost", queued, err)
	}
}

func TestFailedSchemaMigrationRollsBackAndCanBeRetried(t *testing.T) {
	db := schemaTestDB(t)
	migration := &gormigrate.Migration{
		ID: "20261210000000",
		Migrate: func(tx *gorm.DB) error {
			return tx.Exec(`CREATE TABLE fixture (id INTEGER PRIMARY KEY);
				INSERT INTO fixture VALUES (1); INSERT INTO fixture VALUES (1);`).Error
		},
	}
	migrator := schemaMigrator(db, []*gormigrate.Migration{migration})
	if err := migrator.Migrate(); err == nil {
		t.Fatal("broken migration succeeded")
	}
	if db.Migrator().HasTable("fixture") {
		t.Fatal("failed migration left partial schema")
	}
	if db.Migrator().HasTable(schemaMigrationsTable) {
		t.Fatal("failed migration committed its status table")
	}
	migration.Migrate = func(tx *gorm.DB) error {
		return tx.Exec("CREATE TABLE fixture (id INTEGER PRIMARY KEY);").Error
	}
	if err := migrator.Migrate(); err != nil {
		t.Fatal("migration could not be retried", err)
	}
}

func TestSchemaAndAppliedMarkerShareOneTransaction(t *testing.T) {
	db := schemaTestDB(t)
	migrator := schemaMigrator(db, schemaMigrations(false))
	if err := db.Exec("CREATE TABLE schema_migrations(id TEXT PRIMARY KEY)").Error; err != nil {
		t.Fatal(err)
	}
	// Refuse the status write after the DDL has run. The application tables
	// must be rolled back too, rather than surviving without a version marker.
	if err := db.Exec(`CREATE TRIGGER reject_status BEFORE INSERT ON schema_migrations
		BEGIN SELECT RAISE(ABORT, 'fixture status failure'); END;`).Error; err != nil {
		t.Fatal(err)
	}
	if err := migrator.Migrate(); err == nil {
		t.Fatal("status failure did not fail migration")
	}
	if db.Migrator().HasTable("profiles") {
		t.Fatal("schema committed without its applied marker")
	}
	if err := db.Exec("DROP TRIGGER reject_status").Error; err != nil {
		t.Fatal(err)
	}
	if err := migrator.Migrate(); err != nil {
		t.Fatal("retry after status failure", err)
	}
	if err := db.Exec(`CREATE TRIGGER reject_rollback BEFORE DELETE ON schema_migrations
		BEGIN SELECT RAISE(ABORT, 'fixture rollback failure'); END;`).Error; err != nil {
		t.Fatal(err)
	}
	if err := migrator.RollbackLast(); err == nil {
		t.Fatal("rollback status failure did not fail migration")
	}
	if !db.Migrator().HasTable("journal_entries") || db.Migrator().HasTable("log_entries") {
		t.Fatal("rollback dropped the schema without updating its marker")
	}
	if err := db.Exec("DROP TRIGGER reject_rollback").Error; err != nil {
		t.Fatal(err)
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal("retry after rollback status failure", err)
	}
}

func TestGORMModelsCanCreateAndUpgradeTablesThroughGormigrate(t *testing.T) {
	db := schemaTestDB(t)
	type fixture struct {
		ID   string `gorm:"primaryKey"`
		Name string
	}
	type expandedFixture struct{ Description string }
	migrations := []*gormigrate.Migration{{
		ID: "20261210000000",
		Migrate: func(tx *gorm.DB) error {
			return tx.Table("fixture").Migrator().CreateTable(&fixture{})
		},
	}, {
		ID: "20261210000001",
		Migrate: func(tx *gorm.DB) error {
			return tx.Table("fixture").Migrator().AddColumn(&expandedFixture{}, "Description")
		},
		Rollback: func(tx *gorm.DB) error {
			return tx.Table("fixture").Migrator().DropColumn(&expandedFixture{}, "Description")
		},
	}}
	migrator := schemaMigrator(db, migrations)
	if err := migrator.MigrateTo("20261210000000"); err != nil {
		t.Fatal(err)
	}
	if err := db.Table("fixture").Create(&fixture{ID: "stable", Name: "Preserved"}).Error; err != nil {
		t.Fatal(err)
	}
	if err := migrator.Migrate(); err != nil {
		t.Fatal(err)
	}
	if !db.Table("fixture").Migrator().HasColumn(&expandedFixture{}, "Description") {
		t.Fatal("model-based migration did not add its column")
	}
	if err := migrator.RollbackLast(); err != nil {
		t.Fatal(err)
	}
	var restored fixture
	if err := db.Table("fixture").Where("id = ?", "stable").Take(&restored).Error; err != nil ||
		restored.Name != "Preserved" {
		t.Fatal("model-based schema changes lost the original record", err)
	}
}

// Frozen schema of the SQLite backend before the ORM. This must not be built from
// the current migrations: the test verifies adoption of an existing database.
const originalSchema = `
CREATE TABLE profiles (
 id TEXT PRIMARY KEY, name TEXT NOT NULL, endpoint TEXT NOT NULL,
 transport TEXT NOT NULL, configuration BLOB NOT NULL,
 identity BLOB NOT NULL UNIQUE, position INTEGER NOT NULL
);
CREATE TABLE migration_flags (name TEXT PRIMARY KEY);
CREATE TABLE app_routing (singleton INTEGER PRIMARY KEY CHECK(singleton=1), settings BLOB NOT NULL);
CREATE TABLE app_settings (singleton INTEGER PRIMARY KEY CHECK(singleton=1), settings BLOB NOT NULL);
CREATE TABLE log_entries (
 id INTEGER PRIMARY KEY AUTOINCREMENT, client_id TEXT UNIQUE,
 time TEXT NOT NULL, level TEXT NOT NULL, source TEXT NOT NULL,
 component TEXT NOT NULL, message TEXT NOT NULL, search_text TEXT NOT NULL, profile_name TEXT NOT NULL,
 session_id TEXT NOT NULL
);
CREATE INDEX log_entries_time ON log_entries(time);
CREATE INDEX log_entries_source_id ON log_entries(source,id);
CREATE TABLE vpn_sessions (
 id TEXT PRIMARY KEY, profile_id TEXT NOT NULL, profile_name TEXT NOT NULL,
 started_at TEXT NOT NULL, ended_at TEXT NOT NULL, state TEXT NOT NULL,
 stats BLOB NOT NULL, error BLOB
);
CREATE INDEX vpn_sessions_started ON vpn_sessions(started_at);
PRAGMA user_version=1;
`

func TestGORMAdoptsExistingSQLiteWithoutRewritingData(t *testing.T) {
	ctx := context.Background()
	directory := t.TempDir()
	path := filepath.Join(directory, Filename)
	if err := os.WriteFile(path, nil, 0600); err != nil {
		t.Fatal(err)
	}
	handle, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { handle.Close() })
	if _, err := handle.ExecContext(ctx, originalSchema); err != nil {
		t.Fatal(err)
	}
	private := make([]byte, 32)
	private[0] = 7
	key, err := ecdh.X25519().NewPrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	public := base64.StdEncoding.EncodeToString(key.PublicKey().Bytes())
	profileJSON := []byte(fmt.Sprintf(`{"ClientID":1,"Protocol":"wss",
		"ClientPrivateKey":"%s","ClientPublicKey":"%s","X25519PublicKey":"%s",
		"WSSettings":{"TunName":"tun0","Server":{"Domain":"example.invalid"},"Port":443,
		"IPv4Subnet":"10.42.0.0/24","DialTimeout":"5s"}}`,
		base64.StdEncoding.EncodeToString(private), public, public))
	settingsJSON := []byte(`{"revision":7,"theme_mode":"dark","ui_scale":1,"selected_profile_id":"stable"}`)
	if _, err := handle.ExecContext(ctx, `INSERT INTO profiles
		(id,name,endpoint,transport,configuration,identity,position) VALUES(?,?,?,?,?,?,?)`,
		"stable", "O'Brien", "wss://example.invalid:443/ws", "wss", profileJSON, []byte{0, 1, 2}, 12); err != nil {
		t.Fatal(err)
	}
	if _, err := handle.ExecContext(ctx, "INSERT INTO app_settings VALUES(1,?)", settingsJSON); err != nil {
		t.Fatal(err)
	}
	if _, err := handle.ExecContext(ctx, "INSERT INTO migration_flags VALUES('profiles_json')"); err != nil {
		t.Fatal(err)
	}
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	settings, found, err := db.Settings(models.AppSettings{})
	if err != nil || !found || settings.Revision != 7 || settings.ThemeMode != "dark" {
		t.Fatal("existing settings lost", err)
	}
	profiles, err := db.ProfileSummaries()
	if err != nil || len(profiles) != 1 || profiles[0].ID != "stable" ||
		profiles[0].Name != "O'Brien" {
		t.Fatal("existing profile could not be read through GORM", err)
	}
	done, err := db.MigrationDone("profiles_json")
	if err != nil || !done {
		t.Fatal("JSON import completion marker lost", err)
	}
	var persisted []byte
	if err := handle.QueryRowContext(ctx, "SELECT configuration FROM profiles WHERE id='stable'").Scan(&persisted); err != nil {
		t.Fatal(err)
	}
	if string(persisted) != string(profileJSON) {
		t.Fatal("existing private configuration was rewritten")
	}
	var position int
	if err := handle.QueryRowContext(ctx, "SELECT position FROM profiles WHERE id='stable'").Scan(&position); err != nil || position != 12 {
		t.Fatal("existing profile order changed", err)
	}
	var count int
	if err := handle.QueryRowContext(ctx, "SELECT COUNT(*) FROM schema_migrations").Scan(&count); err != nil || count != 11 {
		t.Fatal("existing SQLite schema was not adopted and upgraded", err)
	}
}

func TestDatabaseReopensPreviewSchemaAndDefaultsOnlyMissingPreferences(t *testing.T) {
	directory := t.TempDir()
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	saved, err := db.SaveSettings(models.AppSettings{
		ThemeMode: "dark", UIScale: 1.25, SelectedProfileID: "preview-profile",
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := db.db.Exec(previewFrontendPreferences).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.db.Table(schemaMigrationsTable).Create(map[string]any{"id": previewFrontendPreferencesID}).Error; err != nil {
		t.Fatal(err)
	}
	reopened, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer reopened.Close()
	defaults := models.AppSettings{ThemeMode: "system", UIScale: 1}
	expected := defaults
	expected.Revision = saved.Revision
	expected.SelectedProfileID = saved.SelectedProfileID
	actual, found, err := reopened.Settings(defaults)
	if err != nil || !found || actual != expected {
		t.Fatal("opening the preview database did not default missing fields and retain stored fields", err)
	}
	saved, err = reopened.SaveSettings(models.AppSettings{
		Revision: actual.Revision, ThemeMode: "dark", UIScale: 1.25,
		SelectedProfileID: actual.SelectedProfileID,
	})
	if err != nil {
		t.Fatal(err)
	}
	restored, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer restored.Close()
	actual, found, err = restored.Settings(defaults)
	if err != nil || !found || actual != saved {
		t.Fatal("opening the preview database changed settings", err)
	}
}

func TestDatabaseRejectsUnknownSchemaMigrationsWithoutChangingSettings(t *testing.T) {
	directory := t.TempDir()
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	saved, err := db.SaveSettings(models.AppSettings{ThemeMode: "system", UIScale: 1})
	if err != nil {
		t.Fatal(err)
	}
	if err := db.db.Table(schemaMigrationsTable).Create(map[string]any{"id": "20990101000000"}).Error; err != nil {
		t.Fatal(err)
	}
	if opened, err := Open(directory); err == nil {
		opened.Close()
		t.Fatal("an older backend accepted a future schema")
	} else if strings.Contains(err.Error(), "20990101000000") {
		t.Fatal("internal SQL details escaped the storage boundary")
	}
	actual, found, err := db.Settings(models.AppSettings{})
	if err != nil || !found || actual != saved {
		t.Fatal("rejecting future schema changed settings", err)
	}
}

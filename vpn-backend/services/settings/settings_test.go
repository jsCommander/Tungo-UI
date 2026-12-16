package settings_test

import (
	"strings"
	"testing"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/settings"
)

func TestDefaultsValidationRevisionAndPersistence(t *testing.T) {
	dir := t.TempDir()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	service, err := settings.New(db)
	if err != nil || service.Snapshot() != settings.Default() {
		t.Fatal("incorrect initial preferences", err)
	}
	next := service.Snapshot()
	next.ThemeMode = "dark"
	next.SelectedProfileID = "stable-id"
	next.SFXMuted = true
	saved, err := service.Save(next)
	if err != nil || saved.Revision != 1 || service.Snapshot() != saved {
		t.Fatal("preferences not confirmed", err)
	}
	if _, err := service.Save(next); err == nil {
		t.Fatal("stale preferences replaced newer revision")
	}
	for _, invalid := range []models.AppSettings{
		{Revision: 1, ThemeMode: "invalid", UIScale: 1},
		{Revision: 1, ThemeMode: "dark", UIScale: 0},
		{Revision: 1, ThemeMode: "dark", UIScale: 1, SelectedProfileID: strings.Repeat("x", 129)},
		{Revision: 1 << 53, ThemeMode: "dark", UIScale: 1},
		{Revision: 1<<53 - 1, ThemeMode: "dark", UIScale: 1},
	} {
		if _, err := service.Save(invalid); err == nil || service.Snapshot() != saved {
			t.Fatal("invalid preferences changed confirmed state")
		}
	}
	db.Close()
	db, err = database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	restored, err := settings.New(db)
	if err != nil || restored.Snapshot() != saved {
		t.Fatal("preferences lost after restart", err)
	}
	db.Close()
	next = saved
	next.ThemeMode = "light"
	if _, err := restored.Save(next); err == nil || restored.Snapshot() != saved {
		t.Fatal("failed storage changed confirmed preferences")
	}
}

func TestInvalidStoredPreferencesAreNotReplacedByDefaults(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	// Storage persists structures; interpreting permitted values belongs here.
	if _, err := db.SaveSettings(models.AppSettings{ThemeMode: "invalid", UIScale: 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := settings.New(db); err == nil {
		t.Fatal("invalid persisted settings silently replaced")
	}
}

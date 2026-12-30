package routing_test

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/services/routing"
)

func TestJSONRoutingMigratesOnceAndLeavesOriginalUntouched(t *testing.T) {
	dir := t.TempDir()
	settings := routing.Default()
	settings.Revision = 42
	settings.RUPreset = false
	raw := []byte(`{"version":1,"settings":{"revision":42,"ru_preset":false,"bypass_packages":["com.example.direct"],"vpn_packages":["ru.sberbankmobile"]}}`)
	if err := os.Mkdir(filepath.Join(dir, "profiles"), 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "profiles", "routing.json")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if err := routing.MigrateJSON(db); err != nil {
		t.Fatal(err)
	}
	rules := routing.New(db)
	if got, err := rules.Load(); err != nil || !reflect.DeepEqual(got, settings) {
		t.Fatal("routing migration failed")
	}
	next := settings
	next.Revision++
	next.RUPreset = true
	next.IPRoutePreset = false
	if err := rules.Save(next); err != nil {
		t.Fatal(err)
	}
	if got, err := routing.New(db).Load(); err != nil || !reflect.DeepEqual(got, next) {
		t.Fatal("JSON settings replaced SQLite data")
	}
	unchanged, _ := os.ReadFile(path)
	if string(unchanged) != string(raw) {
		t.Fatal("migration input changed")
	}
}

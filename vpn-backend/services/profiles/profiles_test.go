package profiles

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/internal/testprofile"
	"tungo-app/vpn-backend/models"
)

func list(t *testing.T, p *Profiles) []models.VPNProfileSummary {
	t.Helper()
	rows, err := p.Summaries()
	if err != nil {
		t.Fatal(err)
	}
	return rows
}

func fixtureJSON(t *testing.T) []byte {
	t.Helper()
	return testprofile.JSON(t)
}

func openProfiles(t *testing.T, dir string) *Profiles {
	t.Helper()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if err := MigrateJSON(db); err != nil {
		t.Fatal(err)
	}
	result, err := New(db)
	if err != nil {
		t.Fatal(err)
	}
	return result
}

func TestProfilesPersistWithoutExposingSecrets(t *testing.T) {
	dir := t.TempDir()
	p := openProfiles(t, dir)
	info, err := p.Import("Example", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if info.ID == "" || info.Name != "Example" || info.Endpoint != "wss://example.invalid:443/ws" {
		t.Fatal("incorrect summary")
	}
	raw, err := json.Marshal(list(t, p))
	if err != nil || bytes.Contains(raw, []byte("Key")) || bytes.Contains(raw, []byte("ClientID")) {
		t.Fatal("metadata exposed secrets")
	}
	infoFile, err := os.Stat(filepath.Join(dir, database.Filename))
	if err != nil || infoFile.Mode().Perm() != 0600 {
		t.Fatal("database must be private")
	}
	loaded := openProfiles(t, dir)
	if rows := list(t, loaded); len(rows) != 1 || rows[0].ID != info.ID {
		t.Fatal("profile did not survive restart")
	}
	if _, err := loaded.Import("Duplicate", fixtureJSON(t)); err == nil {
		t.Fatal("duplicate identity accepted")
	}
	if _, err := loaded.Delete(info.ID); err != nil {
		t.Fatal(err)
	}
	if len(list(t, openProfiles(t, dir))) != 0 {
		t.Fatal("deletion did not persist")
	}
}

func TestProfileUsesSelectedTransportAfterReload(t *testing.T) {
	for _, tt := range []struct {
		protocol string
		port     int
	}{
		{protocol: "UDP", port: 9090},
		{protocol: "TCP", port: 8080},
	} {
		t.Run(tt.protocol, func(t *testing.T) {
			dir := t.TempDir()
			p := openProfiles(t, dir)
			var config map[string]any
			if err := json.Unmarshal(fixtureJSON(t), &config); err != nil {
				t.Fatal(err)
			}
			config["Protocol"] = tt.protocol
			config[tt.protocol+"Settings"] = map[string]any{
				"TunName": "tun0", "Server": map[string]string{"IPv6": "2001:db8::1"},
				"Port": tt.port, "IPv4Subnet": "10.42.0.0/24", "DialTimeout": "5s",
			}
			raw, err := json.Marshal(config)
			if err != nil {
				t.Fatal(err)
			}
			info, err := p.Import("", raw)
			if err != nil {
				t.Fatal(err)
			}
			transport := strings.ToLower(tt.protocol)
			endpoint := transport + "://[2001:db8::1]:" + strconv.Itoa(tt.port)
			if info.Name != endpoint || info.Endpoint != endpoint || info.Transport != transport {
				t.Fatalf("incorrect %s summary: %+v", tt.protocol, info)
			}
			reloaded := openProfiles(t, dir)
			if items := list(t, reloaded); len(items) != 1 || items[0] != info {
				t.Fatalf("%s summary did not survive restart", tt.protocol)
			}
			stored, err := reloaded.Configuration(info.ID)
			if err != nil {
				t.Fatal(err)
			}
			settings, err := stored.ActiveSettings()
			if err != nil || settings.Port != tt.port {
				t.Fatalf("reloaded configuration did not select %s settings", tt.protocol)
			}
		})
	}
}

func TestRejectedImportsDoNotMutateDatabaseOrEchoInput(t *testing.T) {
	p := openProfiles(t, t.TempDir())
	for _, raw := range [][]byte{[]byte(`{"private":"do-not-echo-this"`), []byte(`null`), []byte(strings.Repeat("x", MaxImportBytes+1)), []byte(strings.ReplaceAll(string(fixtureJSON(t)), `"wss"`, `"udp"`))} {
		if _, err := p.Import("test", raw); err == nil || strings.Contains(err.Error(), "do-not-echo") {
			t.Fatal("unsafe rejection", err)
		}
		if len(list(t, p)) != 0 {
			t.Fatal("rejected import changed profiles")
		}
	}
}

func TestJSONMigrationPreservesIDsAndOriginalFileAndDoesNotResurrectDeletedProfiles(t *testing.T) {
	dir := t.TempDir()
	var configuration any
	if err := json.Unmarshal(fixtureJSON(t), &configuration); err != nil {
		t.Fatal(err)
	}
	source := map[string]any{"version": 1, "profiles": []any{map[string]any{
		"info":          models.VPNProfileSummary{ID: "stable-profile-id", Name: "Preserved"},
		"configuration": configuration,
	}}}
	raw, err := json.Marshal(source)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(dir, "profiles"), 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "profiles", "profiles.json")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	p := openProfiles(t, dir)
	if rows := list(t, p); len(rows) != 1 || rows[0].ID != "stable-profile-id" {
		t.Fatal("profile IDs lost")
	}
	if _, err := p.Configuration("stable-profile-id"); err != nil {
		t.Fatal(err)
	}
	unchanged, _ := os.ReadFile(path)
	if !bytes.Equal(raw, unchanged) {
		t.Fatal("original JSON modified")
	}
	if _, err := p.Delete("stable-profile-id"); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("no longer a usable storage format"), 0600); err != nil {
		t.Fatal(err)
	}
	if len(list(t, openProfiles(t, dir))) != 0 {
		t.Fatal("JSON profile resurrected on restart")
	}
}

func TestInvalidProfileIsIsolatedUntilReplaced(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "profiles")
	if err := os.Mkdir(path, 0700); err != nil {
		t.Fatal(err)
	}
	old := `{"ClientID":1,"ClientPublicKey":"AA=="}`
	data := `{"version":1,"profiles":[
		{"info":{"id":"old","name":"Old"},"configuration":` + old + `},
		{"info":{"id":"good","name":"Good"},"configuration":` + string(fixtureJSON(t)) + `},
		{"info":{"id":"broken","name":"Broken"},"configuration":{}}
	]}`
	if err := os.WriteFile(filepath.Join(path, "profiles.json"), []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	p := openProfiles(t, dir)
	if _, err := p.Update("old", "Renamed", nil); err != nil {
		t.Fatal(err)
	}
	p = openProfiles(t, dir)
	items := list(t, p)
	if len(items) != 3 || !items[0].Invalid || items[0].Name != "Renamed" || items[1].Invalid || !items[2].Invalid {
		t.Fatal("mixed profiles not preserved")
	}
	row, err := p.db.Profile("old")
	if err != nil || string(row.Configuration) != old {
		t.Fatal("rename changed invalid configuration", err)
	}
	if _, err := p.Configuration("old"); err == nil || err.(*models.AppError).Code != "invalid_profile" {
		t.Fatal("invalid connection was not rejected", err)
	}
	if _, err := p.Configuration("good"); err != nil {
		t.Fatal(err)
	}
	if _, err := p.Update("old", "Wrong", []byte("{}")); err == nil || !list(t, p)[0].Invalid {
		t.Fatal("invalid replacement accepted")
	}
	if _, err := p.Update("old", "Duplicate", fixtureJSON(t)); err == nil {
		t.Fatal("duplicate replacement accepted")
	}
	for _, id := range []string{"good", "broken"} {
		if _, err := p.Delete(id); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := p.Update("old", "Fixed", fixtureJSON(t)); err != nil {
		t.Fatal(err)
	}
	p = openProfiles(t, dir)
	if _, err := p.Configuration("old"); err != nil || len(list(t, p)) != 1 || list(t, p)[0].Invalid {
		t.Fatal("replacement did not survive restart", err)
	}
}

func TestRejectMismatchedMLKEMKeys(t *testing.T) {
	var config map[string]any
	if err := json.Unmarshal(fixtureJSON(t), &config); err != nil {
		t.Fatal(err)
	}
	config["ClientMLKEMPrivateKey"] = bytes.Repeat([]byte{1}, 64)
	raw, err := json.Marshal(config)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Decode(raw); err == nil || err.(*models.AppError).Code != "invalid_keys" {
		t.Fatal("mismatched keys not rejected", err)
	}
}

func TestRuntimeProfilesNeverReadJSONStorage(t *testing.T) {
	dir := t.TempDir()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	sourceDir := filepath.Join(dir, "profiles")
	if err := os.Mkdir(sourceDir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(sourceDir, "profiles.json"), []byte("invalid migration input"), 0600); err != nil {
		t.Fatal(err)
	}
	// An explicit migration rejects the input; the regular feature knows only SQL.
	if MigrateJSON(db) == nil {
		t.Fatal("invalid migration input accepted")
	}
	p, err := New(db)
	if err != nil || len(list(t, p)) != 0 {
		t.Fatal("runtime feature opened JSON instead of SQLite", err)
	}
	db.Close()
	if _, err := New(db); err == nil {
		t.Fatal("failed database was replaced by a JSON fallback")
	}
}

func TestFailedJSONMigrationIsAtomicAndCanBeRetried(t *testing.T) {
	dir := t.TempDir()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	config := json.RawMessage(fixtureJSON(t))
	source := map[string]any{"version": 1, "profiles": []any{
		map[string]any{"info": models.VPNProfileSummary{ID: "first", Name: "First"}, "configuration": config},
		map[string]any{"info": models.VPNProfileSummary{ID: "first", Name: "Duplicate ID"}, "configuration": map[string]any{}},
	}}
	raw, _ := json.Marshal(source)
	if err := os.Mkdir(filepath.Join(dir, "profiles"), 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "profiles", "profiles.json")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	if err := MigrateJSON(db); err == nil {
		t.Fatal("invalid migration input accepted")
	}
	all, err := db.ProfileSummaries()
	if err != nil || len(all) != 0 {
		t.Fatal("partial migration committed")
	}
	done, err := db.MigrationDone("profiles_json")
	if err != nil || done {
		t.Fatal("failed migration marked complete")
	}
	source["profiles"] = source["profiles"].([]any)[:1]
	raw, _ = json.Marshal(source)
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	if err := MigrateJSON(db); err != nil {
		t.Fatal(err)
	}
	p, err := New(db)
	if err != nil || len(list(t, p)) != 1 {
		t.Fatal("repaired migration did not retry", err)
	}
}

func TestInsecureAndCorruptMigrationInputsAreNotImportedOrOverwritten(t *testing.T) {
	for _, mode := range []os.FileMode{0600, 0644} {
		dir := t.TempDir()
		if err := os.Mkdir(filepath.Join(dir, "profiles"), 0700); err != nil {
			t.Fatal(err)
		}
		path := filepath.Join(dir, "profiles", "profiles.json")
		raw := []byte("broken fixture")
		if err := os.WriteFile(path, raw, mode); err != nil {
			t.Fatal(err)
		}
		db, err := database.Open(dir)
		if err != nil {
			t.Fatal(err)
		}
		if err := MigrateJSON(db); err == nil {
			t.Fatal("unsafe migration input accepted")
		}
		db.Close()
		actual, _ := os.ReadFile(path)
		if !bytes.Equal(raw, actual) {
			t.Fatal("migration input overwritten")
		}
	}
}

func TestDNSCannotInjectScutilCommands(t *testing.T) {
	var config map[string]any
	if err := json.Unmarshal(fixtureJSON(t), &config); err != nil {
		t.Fatal(err)
	}
	settings := config["WSSettings"].(map[string]any)
	settings["IPv6Subnet"] = "fd42::/64"
	settings["DNSv6"] = []string{"fe80::1%zone\nremove Setup:/Network"}
	raw, _ := json.Marshal(config)
	if _, err := Decode(raw); err == nil {
		t.Fatal("unsafe DNS accepted")
	}
}

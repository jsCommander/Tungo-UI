// Command seed prepares one new, offline test store. It is never linked into TunGo.
package main

import (
	"cmp"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/internal/testprofile"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/routing"
	"tungo-app/vpn-backend/services/settings"
	"tungo-app/vpn-backend/utils"
)

type dataset struct {
	Profiles []testprofile.Profile     `json:"profiles"`
	Imports  []testprofile.Profile     `json:"imports"`
	Legacy   string                    `json:"legacy"`
	Logs     []models.JournalEntry     `json:"logs"`
	Sessions []models.VPNSessionRecord `json:"sessions"`
	Settings models.AppSettings        `json:"settings"`
	Routing  models.AppRoutingSettings `json:"routing"`
}

func main() {
	if len(os.Args) != 2 || !filepath.IsAbs(os.Args[1]) {
		fmt.Fprintln(os.Stderr, "expected a fresh session directory")
		os.Exit(2)
	}
	if err := prepare(os.Args[1]); err != nil {
		fmt.Fprintln(os.Stderr, "prepare test data:", err)
		os.Exit(1)
	}
}

func prepare(dir string) error {
	input, err := os.Open(filepath.Join(dir, "seed.json"))
	if err != nil {
		return err
	}
	defer input.Close()
	d := dataset{Settings: settings.Default(), Routing: routing.Default()}
	decoder := json.NewDecoder(input)
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&d); err != nil {
		return err
	}
	if decoder.Decode(new(any)) != io.EOF {
		return errors.New("unexpected trailing data")
	}
	root := filepath.Join(dir, "data")
	if err := os.Mkdir(root, 0700); err != nil {
		return err // Never reuse an existing database.
	}
	for i, profile := range d.Imports {
		raw, err := profile.JSON()
		if err != nil {
			return err
		}
		if err := os.WriteFile(filepath.Join(root, fmt.Sprintf("import-%d.json", i)), raw, 0600); err != nil {
			return err
		}
	}
	if d.Legacy != "" {
		if len(d.Profiles) != 0 {
			return errors.New("legacy migration requires an empty profile store")
		}
		folder := filepath.Join(root, "profiles")
		if err := os.Mkdir(folder, 0700); err != nil {
			return err
		}
		name, _ := json.Marshal(d.Legacy)
		old := fmt.Sprintf(`{"version":1,"profiles":[{"info":{"id":"legacy","name":%s,"endpoint":"example.invalid:443","transport":"wss"},"configuration":{"ClientID":1}}]}`, name)
		if err := os.WriteFile(filepath.Join(folder, "profiles.json"), []byte(old), 0600); err != nil {
			return err
		}
	}
	db, err := database.Open(root)
	if err != nil {
		return err
	}
	defer db.Close()
	return d.populate(db)
}

func (d dataset) populate(db *database.Database) error {
	store, err := profiles.New(db)
	if err != nil {
		return err
	}
	for i, p := range d.Profiles {
		p.Server = cmp.Or(p.Server, uint64(i+1))
		raw, err := p.JSON()
		if err != nil {
			return err
		}
		if _, err := store.Import(cmp.Or(p.Name, fmt.Sprintf("Тестовый профиль %d", i+1)), raw); err != nil {
			return fmt.Errorf("profile %d: %w", i+1, err)
		}
	}
	if d.Settings != settings.Default() {
		prefs, err := settings.New(db)
		if err != nil {
			return err
		}
		if _, err := prefs.Save(d.Settings); err != nil {
			return err
		}
	}
	if d.Routing != routing.Default() {
		if err := routing.Validate(d.Routing); err != nil {
			return err
		}
		if err := routing.New(db).Save(d.Routing); err != nil {
			return err
		}
	}
	// Historical data predates UI startup, including the time spent seeding.
	now := time.Now().Add(-5 * time.Minute)
	for i, s := range d.Sessions {
		s.ID = cmp.Or(s.ID, fmt.Sprintf("session-%d", i+1))
		s.State = cmp.Or(s.State, models.Disconnected)
		s.StartedAt = cmp.Or(s.StartedAt, utils.UTCTimestamp(now.Add(-time.Hour)))
		s.EndedAt = cmp.Or(s.EndedAt, utils.UTCTimestamp(now))
		if err := db.SaveSession(s); err != nil {
			return err
		}
	}
	if len(d.Logs) == 0 {
		return nil
	}
	logs, err := journal.New(db, "test")
	if err != nil {
		return err
	}
	for i := range d.Logs {
		e := &d.Logs[i]
		e.Time = cmp.Or(e.Time, utils.UTCTimestamp(now.Add(time.Duration(i-len(d.Logs))*time.Millisecond)))
		e.Level = cmp.Or(e.Level, "info")
		e.Source = cmp.Or(e.Source, "SERVICE")
		e.Component = cmp.Or(e.Component, "VPN")
		e.Message = cmp.Or(e.Message, "Session closed")
	}
	logs.RecordDiagnostics(d.Logs...)
	if _, _, failure := logs.Status(); failure != "" {
		return errors.New("journal write failed")
	}
	return nil
}

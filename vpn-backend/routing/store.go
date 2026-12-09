package routing

import (
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"

	"tungo-app/vpn-backend/failure"
)

type savedSettings struct {
	Version  int      `json:"version"`
	Settings Settings `json:"settings"`
}

// Store is accessed under the connection controller's lock. A corrupt routing
// file is exposed through Failure without hiding otherwise valid saved configs.
type Store struct {
	directory string
	settings  Settings
	loadError *failure.Error
}

func Open(directory string) *Store {
	s := &Store{directory: directory, settings: Default()}
	path := filepath.Join(directory, "routing.json")
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return s
	}
	if err != nil || !info.Mode().IsRegular() ||
		(runtime.GOOS != "windows" && info.Mode().Perm() != 0600) || info.Size() > 256*1024 {
		s.loadError = failure.New("routing_storage", "Не удалось безопасно прочитать настройки маршрутизации. Исходный файл не изменён.")
		return s
	}
	raw, err := os.ReadFile(path)
	var file savedSettings
	if err == nil {
		err = json.Unmarshal(raw, &file)
	}
	var settings Settings
	if err == nil && file.Version == 1 {
		settings, err = Normalize(file.Settings)
	} else if err == nil {
		err = errors.New("routing version")
	}
	if err != nil {
		s.loadError = failure.New("routing_corrupt", "Настройки маршрутизации повреждены. Сбросьте их явно; профили сохранены.")
		return s
	}
	s.settings = settings
	return s
}

func (s *Store) Settings() Settings      { return s.settings.Clone() }
func (s *Store) Failure() *failure.Error { return s.loadError }

// Save persists normalized settings before replacing the in-memory selection.
func (s *Store) Save(settings Settings) error {
	raw, err := json.Marshal(savedSettings{Version: 1, Settings: settings})
	if err != nil {
		return failure.New("routing_storage", "Не удалось подготовить настройки маршрутизации.")
	}
	f, err := os.CreateTemp(s.directory, ".routing-*")
	if err != nil {
		return failure.New("routing_storage", "Не удалось сохранить настройки маршрутизации.")
	}
	defer os.Remove(f.Name())
	err = f.Chmod(0600)
	if err == nil {
		var n int
		n, err = f.Write(raw)
		if err == nil && n != len(raw) {
			err = io.ErrShortWrite
		}
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err == nil {
		err = closeErr
	}
	if err == nil {
		err = os.Rename(f.Name(), filepath.Join(s.directory, "routing.json"))
	}
	if err != nil {
		return failure.New("routing_storage", "Не удалось сохранить маршрутизацию. Предыдущие настройки не изменены.")
	}
	s.settings, s.loadError = settings.Clone(), nil
	return nil
}

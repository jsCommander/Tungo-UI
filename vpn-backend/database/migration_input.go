package database

import (
	"errors"
	"io"
	"os"
	"path/filepath"

	"tungo-app/vpn-backend/models"
)

// ReadMigrationInput is used only by the explicit JSON-to-SQLite migration.
// Insecure files and symlinks are rejected; original inputs are not changed.
func (d *Database) ReadMigrationInput(name string, limit int64) ([]byte, error) {
	if name != "profiles.json" && name != "routing.json" {
		return nil, storageError()
	}
	directory := filepath.Join(d.directory, "profiles")
	info, err := os.Lstat(directory)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return nil, models.NewError("storage", "Небезопасный каталог прежних профилей. Исходные данные не изменены.")
	}
	path := filepath.Join(directory, name)
	info, err = os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil || !info.Mode().IsRegular() || !privateProfileFile(info) || info.Size() > limit {
		return nil, models.NewError("storage", "Небезопасный или слишком большой файл прежнего хранилища. Исходный файл не изменён.")
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, storageError()
	}
	defer file.Close()
	raw, err := io.ReadAll(io.LimitReader(file, limit+1))
	if err != nil || int64(len(raw)) > limit {
		return nil, storageError()
	}
	return raw, nil
}

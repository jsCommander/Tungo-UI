package installer

import (
	"errors"
	"os"
	"path/filepath"
)

// Stage on the destination filesystem, so publishing and restoring the app
// never require a partial recursive copy into a live application directory.
type transaction struct {
	target    string
	stop      func() error
	configure func() error
	undo      func() error
}

// Never replace or recursively remove an unrelated directory at the standard
// install location. A previous TunGo version must have both executables.
func checkDestination(target string, binaries ...string) error {
	info, err := os.Lstat(target)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return os.ErrInvalid
	}
	for _, binary := range binaries {
		path := filepath.Join(target, binary)
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() {
			return os.ErrInvalid
		}
	}
	return nil
}

func (r report) replace(t transaction, stage string) int {
	backup := t.target + ".previous"
	if _, err := os.Lstat(backup); !errors.Is(err, os.ErrNotExist) {
		r.step("log", 0, "An existing backup requires recovery. No files replaced.")
		return failed
	}
	info, err := os.Lstat(t.target)
	previous := err == nil
	if previous && (!info.IsDir() || info.Mode()&os.ModeSymlink != 0) || !previous && !errors.Is(err, os.ErrNotExist) {
		return failed
	}
	r.step("backup", 70, "Preparing the installation backup.")
	if t.stop() != nil {
		return failed
	}
	if previous && os.Rename(t.target, backup) != nil {
		_ = t.undo()
		return failed
	}
	err = os.Rename(stage, t.target)
	moved := err == nil
	if moved {
		r.step("service", 82, "Registering TunGo and the VPN service.")
		err = t.configure()
	}
	if err != nil {
		r.step("rollback", 88, "Restoring the previous installation.")
		if moved && t.stop() != nil {
			return failed
		}
		if moved && os.Rename(t.target, stage) != nil {
			return failed
		}
		if previous && os.Rename(backup, t.target) != nil {
			return failed
		}
		if t.undo() != nil {
			return failed
		}
		if previous {
			return restored
		}
		return rolledBack
	}
	if previous && os.RemoveAll(backup) != nil {
		r.step("log", 0, "Could not remove the previous backup.")
	}
	return 0
}

func (r report) stage(data []byte, target string, fn func(string) int) int {
	z, err := openArchive(data)
	if err != nil {
		return damaged
	}
	dir, err := os.MkdirTemp(filepath.Dir(target), ".tungo-*"+filepath.Ext(target))
	if err != nil {
		return failed
	}
	defer os.RemoveAll(dir)
	if r.extract(z, dir) != nil {
		return damaged
	}
	return fn(dir)
}

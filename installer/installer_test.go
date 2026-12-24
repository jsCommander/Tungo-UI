package installer

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func fixture(t *testing.T, name string, mode os.FileMode) []byte {
	t.Helper()
	var b bytes.Buffer
	w := zip.NewWriter(&b)
	header := &zip.FileHeader{Name: name, Method: zip.Store}
	header.SetMode(mode)
	f, err := w.CreateHeader(header)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.Write([]byte("test contents")); err != nil {
		t.Fatal(err)
	}
	if err = w.Close(); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func TestArchiveRejectsRedirectsAndCorruption(t *testing.T) {
	for _, name := range []string{"../escape", "/absolute", `..\outside`, "C:/file", "Contents/../helper"} {
		if _, err := openArchive(fixture(t, name, 0755)); err == nil {
			t.Errorf("accepted %q", name)
		}
	}
	if _, err := openArchive(fixture(t, "link", os.ModeSymlink|0777)); err == nil {
		t.Fatal("accepted a link")
	}
	data := fixture(t, "helper", 0755)
	data[bytes.Index(data, []byte("test contents"))] ^= 1
	z, err := openArchive(data)
	if err != nil {
		t.Fatal(err)
	}
	if verify(z) == nil {
		t.Fatal("accepted damaged payload")
	}
}

func TestStageAndProgress(t *testing.T) {
	var out bytes.Buffer
	target := filepath.Join(t.TempDir(), "TunGo.app")
	data := fixture(t, "Contents/MacOS/TunGo", 0755)
	code := report{&out}.stage(data, target, func(dir string) int {
		path := filepath.Join(dir, "Contents", "MacOS", "TunGo")
		if b, err := os.ReadFile(path); err != nil || string(b) != "test contents" {
			t.Fatal("bad staged application", err)
		}
		return 0
	})
	if code != 0 {
		t.Fatal(code)
	}
	decoder := json.NewDecoder(&out)
	last := 0
	for {
		var e event
		err := decoder.Decode(&e)
		if err == io.EOF {
			break
		}
		if err != nil || e.Step != "files" || e.Progress <= last {
			t.Fatal(e, err)
		}
		last = e.Progress
	}
	if last != 65 {
		t.Fatal("incomplete progress", last)
	}
}

func TestReplaceAndRollback(t *testing.T) {
	for _, tc := range []struct {
		name           string
		previous, fail bool
		want           int
	}{
		{"fresh", false, false, 0}, {"update", true, false, 0},
		{"failed first install", false, true, rolledBack}, {"failed update", true, true, restored},
	} {
		t.Run(tc.name, func(t *testing.T) {
			parent := t.TempDir()
			target := filepath.Join(parent, "TunGo")
			if tc.previous {
				if err := os.Mkdir(target, 0755); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(filepath.Join(target, "app"), []byte("old"), 0644); err != nil {
					t.Fatal(err)
				}
			}
			undone := false
			tx := transaction{target: target, stop: func() error { return nil }, configure: func() error {
				if tc.fail {
					return errors.New("registration failed")
				}
				return nil
			}, undo: func() error { undone = true; return nil }}
			r := report{io.Discard}
			code := r.stage(fixture(t, "app", 0755), target, func(stage string) int { return r.replace(tx, stage) })
			if code != tc.want || undone != tc.fail {
				t.Fatal(code, undone)
			}
			b, err := os.ReadFile(filepath.Join(target, "app"))
			if tc.want == rolledBack {
				if !os.IsNotExist(err) {
					t.Fatal("partial installation left behind")
				}
			} else {
				want := "test contents"
				if tc.fail {
					want = "old"
				}
				if err != nil || string(b) != want {
					t.Fatal(string(b), err)
				}
			}
			if _, err := os.Stat(target + ".previous"); !os.IsNotExist(err) {
				t.Fatal("stale backup")
			}
		})
	}
}

func TestExistingBackupIsPreserved(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, "TunGo")
	if err := os.Mkdir(target+".previous", 0700); err != nil {
		t.Fatal(err)
	}
	if code := (report{io.Discard}).replace(transaction{target: target}, dir); code != failed {
		t.Fatal(code)
	}
	if _, err := os.Stat(target + ".previous"); err != nil {
		t.Fatal(err)
	}
}

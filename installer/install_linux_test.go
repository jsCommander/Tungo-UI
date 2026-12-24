package installer

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLinuxPathDiagnostics(t *testing.T) {
	const dir = "/usr/local/lib"
	for _, tc := range []struct {
		mode   os.FileMode
		uid    uint32
		isDir  bool
		code   int
		detail string
	}{
		{os.ModeDir | 0755, 1000, true, 14, "owner UID is 1000; expected root (UID 0)"},
		{os.ModeDir | 0775, 0, true, 15, "0775"},
		{0666, 0, false, 15, "0666"},
		{os.ModeSymlink | 0777, 1000, true, 17, "symbolic links"},
		{0644, 0, true, 17, "expected a directory"},
		{os.ModeDir | 0755, 0, false, 17, "expected a regular file"},
	} {
		issue := checkMetadata(dir, tc.mode, tc.uid, tc.isDir)
		if issue == nil {
			t.Fatalf("accepted unsafe metadata: %+v", tc)
		}
		var out bytes.Buffer
		if code := (report{&out}).logPathIssue(issue); code != tc.code {
			t.Errorf("got exit code %d, want %d", code, tc.code)
		}
		var e event
		if err := json.Unmarshal(out.Bytes(), &e); err != nil || e.Step != "log" ||
			e.Code != tc.code || e.Path != dir || !strings.Contains(e.Message, dir) || !strings.Contains(e.Message, tc.detail) {
			t.Errorf("wrong path diagnostic for %+v: %s", tc, out.String())
		}
		if (tc.code == wrongOwner) != (e.Owner != "") {
			t.Errorf("unexpected owner field for code %d", tc.code)
		}
	}
	if checkMetadata(dir, os.ModeDir|0755, 0, true) != nil || checkMetadata(linuxHelper, 0755, 0, false) != nil {
		t.Fatal("rejected protected paths")
	}
}

func TestLinuxUnitDiagnostics(t *testing.T) {
	path := filepath.Join(t.TempDir(), socketUnit)
	if issue := checkUnit(path); issue == nil || issue.code != 18 || issue.path != path {
		t.Fatal("a read failure must not be reported as an unmanaged unit")
	}
	for _, marker := range []string{"", "# Managed by TunGo Setup.\n"} {
		if err := os.WriteFile(path, []byte(marker+"[Socket]\n# private content\n"), 0600); err != nil {
			t.Fatal(err)
		}
		issue := checkUnit(path)
		if marker == "" {
			if issue == nil || issue.code != 16 || issue.path != path || strings.Contains(issue.detail, "private content") {
				t.Fatal("unmanaged unit needs its own diagnostic without file contents")
			}
		} else if issue != nil {
			t.Fatal("rejected a managed unit")
		}
	}
}

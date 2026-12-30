package updates

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
)

type releaseTransport map[string]string

func (r releaseTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	body, exists := r[request.URL.String()]
	status := http.StatusOK
	if !exists {
		status = http.StatusNotFound
	}
	return &http.Response{
		StatusCode: status,
		Body:       io.NopCloser(strings.NewReader(body)), ContentLength: int64(len(body)),
	}, nil
}

func TestGitHubReleaseDownload(t *testing.T) {
	ctx := context.Background()
	const version = "0.3.30"
	const target = "linux/amd64"
	const installer = "TunGo-Setup-0.3.30-linux-x86_64.run"
	const body = "fixture installer"
	sum := sha256.Sum256([]byte(body))
	pkg := releaseAsset{
		Name: installer, State: "uploaded",
		Size: int64(len(body)), Digest: "sha256:" + hex.EncodeToString(sum[:]),
	}
	assets, err := json.Marshal([]releaseAsset{pkg})
	if err != nil {
		t.Fatal(err)
	}
	prefix := releaseURL(version)
	remote := releaseTransport{
		latestRelease:     `{"tag_name":"v0.3.30","body":"## Что нового\r\n\r\n- Один\r\n- Два\r\n## What's new\n- One\n- Two\n## Assets\n- Ignore","assets":` + string(assets) + `}`,
		prefix + pkg.Name: body,
	}
	s := New(t.TempDir(), true, nil)
	bus := events.New(t.Context(), "test")
	s.Download = &bus.Download
	go bus.Run()
	bus.Ready()
	stream, unsubscribe := bus.Subscribe(t.Context())
	defer unsubscribe()
	s.client.Transport = remote
	s.target = target
	s.state = State{Phase: "idle"}
	if state := s.Check(ctx, "0.3.9"); state.Phase != "available" || state.Version != version || state.Size != pkg.Size {
		t.Fatalf("GitHub update not found: %+v", state)
	} else if state.NotesRU != "Один\nДва" || state.NotesEN != "One\nTwo" {
		t.Fatalf("unexpected release notes: %+v", state)
	}
	if state := s.StartDownload(ctx, version); state.Phase != "downloading" {
		t.Fatal("download was not accepted")
	}
	var path string
	deadline := time.After(3 * time.Second)
	for path == "" {
		select {
		case raw := <-stream:
			var msg struct {
				Event string
				Data  events.Download
			}
			if json.Unmarshal(raw, &msg) != nil || msg.Event != "download" || strings.Contains(string(raw), `"path"`) || strings.Contains(string(raw), `"notes_`) {
				t.Fatal("invalid download event")
			}
			state := msg.Data
			if state.Phase == "ready" && state.Downloaded == pkg.Size {
				path = s.State().Path
			} else if state.Phase != "downloading" {
				t.Fatal("incorrect download event", state.Phase)
			}
		case <-deadline:
			t.Fatal("missing download completion event")
		}
	}
	downloaded, err := os.ReadFile(path)
	if err != nil || string(downloaded) != body || filepath.Base(path) != pkg.Name {
		t.Fatalf("incorrect download: %q, %v", downloaded, err)
	}
	if state := s.Check(ctx, "0.3.30"); state.Phase != "current" || state.NotesRU != "" || state.NotesEN != "" {
		t.Fatalf("same version offered as an update: %+v", state)
	}
	remote[prefix+pkg.Name] = strings.Repeat("x", len(body))
	if path, err := s.save(ctx, version, pkg); path != "" || err == nil {
		t.Fatalf("modified package was accepted: %q, %v", path, err)
	}
	entries, err := os.ReadDir(s.root)
	if err != nil || len(entries) != 1 {
		t.Fatalf("failed download left an extra staging directory: %v, %v", entries, err)
	}
}

func TestDesktopUpdatesSelectGodotInstaller(t *testing.T) {
	for target, suffix := range map[string]string{
		"linux/amd64":   "linux-x86_64.run",
		"darwin/amd64":  "macos-universal.zip",
		"darwin/arm64":  "macos-universal.zip",
		"windows/amd64": "windows-x86_64.exe",
	} {
		if got := packageName(target, "1.2.3"); got != "TunGo-Setup-1.2.3-"+suffix {
			t.Errorf("%s: wrong installer %q", target, got)
		}
	}
}

func TestModifiedCachedInstallerIsNotOffered(t *testing.T) {
	path := filepath.Join(t.TempDir(), "installer")
	if err := os.WriteFile(path, []byte("modified"), 0600); err != nil {
		t.Fatal(err)
	}
	expected := sha256.Sum256([]byte("original"))
	var diagnostic string
	s := Service{
		state:  State{Phase: "ready", Path: path, Version: "0.3.35"},
		pkg:    releaseAsset{Size: int64(len("original")), Digest: "sha256:" + hex.EncodeToString(expected[:])},
		report: func(message string) { diagnostic = message },
	}
	if state := s.VerifyDownload("0.3.35"); state.Phase != "download_failed" || state.Path != "" || state.Error == nil || state.Error.Code != 603 {
		t.Fatalf("modified cached installer was offered: %+v", state)
	}
	if !strings.HasPrefix(diagnostic, "603_update_verify_failed: cached update failed SHA-256 verification\n") {
		t.Fatalf("verification failure was not explained safely: %q", diagnostic)
	}
}

func TestUpdateActionsDoNotSwitchToAnotherVersion(t *testing.T) {
	s := Service{state: State{Phase: "available", Version: "0.3.36"}}
	if state := s.StartDownload(t.Context(), "0.3.35"); state.Phase != "version_changed" {
		t.Fatalf("download silently switched versions: %+v", state)
	}
	if state := s.State(); state.Phase != "available" || state.Version != "0.3.36" {
		t.Fatalf("a stale request changed the available update: %+v", state)
	}
	s.state = State{Phase: "ready", Version: "0.3.36", Path: "fixture.pkg"}
	if state := s.VerifyDownload("0.3.35"); state.Phase != "version_changed" || state.Path != "" {
		t.Fatalf("verification exposed a different installer: %+v", state)
	}
}

func TestFailedUpdateCheckReportsHTTPStatus(t *testing.T) {
	var diagnostic string
	s := Service{
		client: &http.Client{Transport: releaseTransport{}},
		report: func(message string) { diagnostic = message },
	}
	if state := s.Check(t.Context(), "0.3.32"); state.Phase != "check_failed" || state.Error == nil || state.Error.Code != 601 {
		t.Fatalf("failed check state: %+v", state)
	}
	if !strings.HasPrefix(diagnostic, "601_update_check_failed: update server returned HTTP 404\n") {
		t.Fatalf("HTTP status was lost: %q", diagnostic)
	}
}

func TestReleaseRedirectDiagnosticKeepsDownloadContext(t *testing.T) {
	var diagnostic string
	s := Service{report: func(message string) { diagnostic = message }}
	const address = "https://release-assets.githubusercontent.com/file.apk?sig=example-signature&se=2026-12-29&jwt=example-token&name=test.apk"
	s.reportFailure(models.PublicErrorCode("update_download_failed"), &url.Error{Op: "Get", URL: address, Err: io.ErrUnexpectedEOF})
	if !strings.Contains(diagnostic, "file.apk?sig=[redacted]&se=2026-12-29&jwt=[redacted]&name=test.apk") ||
		!strings.Contains(diagnostic, "unexpected EOF") || strings.Contains(diagnostic, "example-") {
		t.Fatal(diagnostic)
	}
}

func TestReleaseWithoutVerifiableInstallerCanOnlyBeOpenedManually(t *testing.T) {
	const checksum = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	const installer = "TunGo-Setup-0.3.31-linux-x86_64.run"
	for _, tt := range []struct {
		name  string
		asset releaseAsset
	}{
		{"wrong file", releaseAsset{Name: "TunGo-0.3.31-source.tar.gz", State: "uploaded", Size: 128, Digest: checksum}},
		{"without digest", releaseAsset{Name: installer, State: "uploaded", Size: 128}},
		{"malformed digest", releaseAsset{Name: installer, State: "uploaded", Size: 128, Digest: "sha256:00"}},
		{"unfinished upload", releaseAsset{Name: installer, State: "starter", Size: 128, Digest: checksum}},
	} {
		t.Run(tt.name, func(t *testing.T) {
			assets, err := json.Marshal([]releaseAsset{tt.asset})
			if err != nil {
				t.Fatal(err)
			}
			remote := releaseTransport{latestRelease: `{"tag_name":"v0.3.31","assets":` + string(assets) + `}`}
			s := Service{
				client: &http.Client{Transport: remote},
				target: "linux/amd64",
			}
			if state := s.Check(context.Background(), "0.3.30"); state.Phase != "manual" || state.Version != "0.3.31" {
				t.Fatalf("new release was not offered for manual installation: %+v", state)
			}
			if state := s.StartDownload(context.Background(), ""); state.Phase != "manual" || state.Path != "" {
				t.Fatalf("manual release could be downloaded by the updater: %+v", state)
			}
		})
	}
}

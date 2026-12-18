package updates

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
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
	const body = "fixture installer"
	sum := sha256.Sum256([]byte(body))
	pkg := releaseAsset{
		Name: packageName(target, version), State: "uploaded",
		Size: int64(len(body)), Digest: "sha256:" + hex.EncodeToString(sum[:]),
	}
	assets, err := json.Marshal([]releaseAsset{pkg})
	if err != nil {
		t.Fatal(err)
	}
	prefix := releaseURL(version)
	remote := releaseTransport{
		latestRelease:     `{"tag_name":"v0.3.30","assets":` + string(assets) + `}`,
		prefix + pkg.Name: body,
	}
	s := Service{
		client: &http.Client{Transport: remote}, root: t.TempDir(), target: target,
	}
	if state := s.Check(ctx, "0.3.9"); state.Phase != "available" || state.Version != version || state.Size != pkg.Size {
		t.Fatalf("GitHub update not found: %+v", state)
	}
	path, err := s.save(ctx, version, s.pkg)
	if err != nil {
		t.Fatal(err)
	}
	downloaded, err := os.ReadFile(path)
	if err != nil || string(downloaded) != body || filepath.Base(path) != pkg.Name {
		t.Fatalf("incorrect download: %q, %v", downloaded, err)
	}
	if state := s.Check(ctx, "0.3.30"); state.Phase != "current" {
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

func TestModifiedCachedInstallerIsNotOffered(t *testing.T) {
	path := filepath.Join(t.TempDir(), "installer")
	if err := os.WriteFile(path, []byte("modified"), 0600); err != nil {
		t.Fatal(err)
	}
	expected := sha256.Sum256([]byte("original"))
	s := Service{
		state: State{Phase: "ready", Path: path},
		pkg:   releaseAsset{Size: int64(len("original")), Digest: "sha256:" + hex.EncodeToString(expected[:])},
	}
	if state := s.VerifyDownload(); state.Phase != "download_failed" || state.Path != "" {
		t.Fatalf("modified cached installer was offered: %+v", state)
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
			if state := s.StartDownload(context.Background()); state.Phase != "manual" || state.Path != "" {
				t.Fatalf("manual release could be downloaded by the updater: %+v", state)
			}
		})
	}
}

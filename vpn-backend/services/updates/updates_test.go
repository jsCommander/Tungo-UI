package updates

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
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

func TestSignedReleaseDownload(t *testing.T) {
	ctx := context.Background()
	key, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	const version = "0.3.30"
	const target = "linux/amd64"
	const body = "fixture installer"
	sum := sha256.Sum256([]byte(body))
	pkg := Package{File: packageName(target, version), Size: int64(len(body)), SHA256: hex.EncodeToString(sum[:])}
	apk := pkg
	apk.File = packageName("android/arm64", version)
	apk.VersionCode = 430
	signed, err := json.Marshal(manifest{Schema: 1, Version: version, Packages: map[string]Package{target: pkg, "android/arm64": apk}})
	if err != nil {
		t.Fatal(err)
	}
	prefix := releaseURL(version)
	remote := releaseTransport{
		latestRelease:              `{"tag_name":"v0.3.30"}`,
		prefix + "update.json":     string(signed),
		prefix + "update.json.sig": string(ed25519.Sign(private, signed)),
		prefix + pkg.File:          body,
	}
	s := Service{
		client: &http.Client{Transport: remote}, key: key, root: t.TempDir(), target: target,
	}
	if state := s.Check(ctx, "0.3.9", 0); state.Phase != "available" || state.Version != version {
		t.Fatalf("signed update not found: %+v", state)
	}
	path, err := s.save(ctx, version, pkg)
	if err != nil {
		t.Fatal(err)
	}
	downloaded, err := os.ReadFile(path)
	if err != nil || string(downloaded) != body || filepath.Base(path) != pkg.File {
		t.Fatalf("incorrect download: %q, %v", downloaded, err)
	}
	if state := s.Check(ctx, "0.3.30", 0); state.Phase != "current" {
		t.Fatalf("same version offered as an update: %+v", state)
	}
	s.target = "android/arm64"
	if state := s.Check(ctx, "0.3.29", 430); state.Phase != "current" {
		t.Fatalf("APK with non-increasing versionCode was offered: %+v", state)
	}
	if state := s.Check(ctx, "0.3.29", 429); state.Phase != "available" {
		t.Fatalf("APK with a higher versionCode was not offered: %+v", state)
	}
	s.target = target
	remote[prefix+"update.json"] += " "
	if state := s.Check(ctx, "0.3.29", 0); state.Phase != "check_failed" {
		t.Fatalf("modified manifest was accepted: %+v", state)
	}
	remote[prefix+pkg.File] = strings.Repeat("x", len(body))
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
		pkg:   Package{Size: int64(len("original")), SHA256: hex.EncodeToString(expected[:])},
	}
	if state := s.VerifyDownload(); state.Phase != "download_failed" || state.Path != "" {
		t.Fatalf("modified cached installer was offered: %+v", state)
	}
}

func TestReleaseWithoutUpdateKeyCanOnlyBeOpenedManually(t *testing.T) {
	s := Service{
		client: &http.Client{Transport: releaseTransport{latestRelease: `{"tag_name":"v0.3.31"}`}},
		target: "linux/amd64",
	}
	if state := s.Check(context.Background(), "0.3.30", 0); state.Phase != "manual" || state.Version != "0.3.31" {
		t.Fatalf("new release was not offered for manual installation: %+v", state)
	}
	if state := s.StartDownload(context.Background()); state.Phase != "manual" || state.Path != "" {
		t.Fatalf("manual release could be downloaded by the updater: %+v", state)
	}
}

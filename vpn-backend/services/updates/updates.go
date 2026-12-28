// Package updates checks and downloads TunGo GitHub releases.
package updates

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
)

const releaseRepository = "https://github.com/jsCommander/Tungo-UI/releases"
const latestRelease = "https://api.github.com/repos/jsCommander/Tungo-UI/releases/latest"
const maxPackage = 1024 * 1024 * 1024

var versionPattern = regexp.MustCompile(`^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$`)

// diagnosticError contains only messages safe to include in a journal export.
type diagnosticError string

func (e diagnosticError) Error() string { return string(e) }

type releaseAsset struct {
	Name   string `json:"name"`
	State  string `json:"state"`
	Size   int64  `json:"size"`
	Digest string `json:"digest"`
}

type State struct {
	Phase      string            `json:"phase"`
	Version    string            `json:"version,omitempty"`
	NotesRU    string            `json:"notes_ru,omitempty"`
	NotesEN    string            `json:"notes_en,omitempty"`
	Size       int64             `json:"size,omitempty"`
	Downloaded int64             `json:"downloaded,omitempty"`
	Path       string            `json:"path,omitempty"`
	Error      *models.ErrorCode `json:"error,omitempty"`
}

type Service struct {
	client *http.Client
	root   string
	target string
	report func(string)

	mu    sync.Mutex
	state State
	pkg   releaseAsset
}

func New(root string, enabled bool, report func(string)) *Service {
	s := &Service{
		client: &http.Client{Timeout: 45 * time.Minute, CheckRedirect: checkRedirect},
		root:   filepath.Join(root, "updates"),
		target: runtime.GOOS + "/" + runtime.GOARCH,
		report: report,
		state:  State{Phase: "idle"},
	}
	if !enabled || packageName(s.target, "0.0.0") == "" {
		s.state.Phase = "unavailable"
	}
	return s
}

func (s *Service) State() State {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.state
}

func (s *Service) Check(ctx context.Context, current string) State {
	s.mu.Lock()
	switch s.state.Phase {
	case "unavailable", "checking", "downloading":
		state := s.state
		s.mu.Unlock()
		return state
	}
	previous := s.state
	s.state = State{Phase: "checking"}
	s.mu.Unlock()

	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	release, pkg, err := s.check(ctx, current)
	failure := models.PublicErrorCode("update_check_failed")
	s.reportFailure(failure, err)

	s.mu.Lock()
	defer s.mu.Unlock()
	switch {
	case err != nil:
		s.state = State{Phase: "check_failed", Error: &failure}
	case release.Version == "":
		s.state = State{Phase: "current"}
	case pkg.Name == "":
		s.state = release
		s.state.Phase = "manual"
	case previous.Phase == "ready" && previous.Version == release.Version && s.pkg == pkg:
		s.state = previous
		s.state.NotesRU, s.state.NotesEN = release.NotesRU, release.NotesEN
	default:
		s.state = release
		s.state.Phase = "available"
		s.state.Size = pkg.Size
	}
	s.pkg = pkg
	return s.state
}

func (s *Service) StartDownload(ctx context.Context, version string) State {
	s.mu.Lock()
	defer s.mu.Unlock()
	state := s.stateForVersion(version)
	if state.Phase != "available" && state.Phase != "download_failed" {
		return state
	}
	s.state.Phase = "downloading"
	s.state.Downloaded = 0
	s.state.Error = nil
	go s.download(ctx, s.state.Version, s.pkg)
	return s.state
}

func (s *Service) VerifyDownload(version string) State {
	s.mu.Lock()
	state, pkg := s.stateForVersion(version), s.pkg
	s.mu.Unlock()
	if state.Phase != "ready" {
		return state
	}
	err := verifyFile(state.Path, pkg)
	failure := models.PublicErrorCode("update_verify_failed")
	s.reportFailure(failure, err)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.state != state || s.pkg != pkg {
		return versionChanged()
	}
	if err != nil {
		s.state.Phase = "download_failed"
		s.state.Path = ""
		s.state.Error = &failure
	}
	return s.state
}

// stateForVersion requires s.mu. A client without a selected version may use
// the current state; a stale selection must never expose another installer.
func (s *Service) stateForVersion(version string) State {
	if version != "" && s.state.Version != version {
		return versionChanged()
	}
	return s.state
}

func versionChanged() State {
	failure := models.PublicErrorCode("update_version_changed")
	return State{Phase: "version_changed", Error: &failure}
}

func verifyFile(path string, pkg releaseAsset) error {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() != pkg.Size {
		return diagnosticError("cached update file is missing or has an invalid size")
	}
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	hash := sha256.New()
	n, err := io.Copy(hash, io.LimitReader(file, pkg.Size+1))
	if err != nil || n != pkg.Size || !strings.EqualFold("sha256:"+hex.EncodeToString(hash.Sum(nil)), pkg.Digest) {
		return diagnosticError("cached update failed SHA-256 verification")
	}
	return nil
}

func releaseNotes(body string) (string, string) {
	var ru, en []string
	var items *[]string
	for line := range strings.SplitSeq(body, "\n") {
		line = strings.TrimSpace(line)
		switch line {
		case "## Что нового":
			items = &ru
		case "## What's new":
			items = &en
		case "":
			continue
		default:
			if text, ok := strings.CutPrefix(line, "- "); ok && items != nil {
				*items = append(*items, strings.TrimSpace(text))
			} else {
				items = nil
			}
		}
	}
	return strings.Join(ru, "\n"), strings.Join(en, "\n")
}

func (s *Service) check(ctx context.Context, current string) (State, releaseAsset, error) {
	installed, err := parseVersion(current)
	if err != nil {
		return State{}, releaseAsset{}, err
	}
	var release struct {
		Tag    string         `json:"tag_name"`
		Body   string         `json:"body"`
		Assets []releaseAsset `json:"assets"`
	}
	raw, err := s.read(ctx, latestRelease, 1024*1024)
	if err != nil {
		return State{}, releaseAsset{}, err
	}
	if err := json.Unmarshal(raw, &release); err != nil || !strings.HasPrefix(release.Tag, "v") {
		return State{}, releaseAsset{}, diagnosticError("invalid GitHub release metadata")
	}
	version := strings.TrimPrefix(release.Tag, "v")
	available, err := parseVersion(version)
	if err != nil {
		return State{}, releaseAsset{}, err
	}
	if !newer(available, installed) {
		return State{}, releaseAsset{}, nil
	}
	state := State{Version: version}
	state.NotesRU, state.NotesEN = releaseNotes(release.Body)
	name := packageName(s.target, version)
	for _, asset := range release.Assets {
		if asset.Name == name && asset.State == "uploaded" && asset.Size > 0 && asset.Size <= maxPackage {
			digest, ok := strings.CutPrefix(asset.Digest, "sha256:")
			decoded, err := hex.DecodeString(digest)
			if ok && err == nil && len(decoded) == sha256.Size {
				return state, asset, nil
			}
		}
	}
	return state, releaseAsset{}, nil
}

func (s *Service) download(ctx context.Context, version string, pkg releaseAsset) {
	path, err := s.save(ctx, version, pkg)
	failure := models.PublicErrorCode("update_download_failed")
	s.reportFailure(failure, err)
	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil {
		s.state.Phase = "download_failed"
		s.state.Error = &failure
		return
	}
	s.state.Phase = "ready"
	s.state.Path = path
}

func (s *Service) save(ctx context.Context, version string, pkg releaseAsset) (path string, err error) {
	response, err := s.get(ctx, releaseURL(version)+pkg.Name)
	if err != nil {
		return "", err
	}
	defer response.Body.Close()
	if response.ContentLength >= 0 && response.ContentLength != pkg.Size {
		return "", diagnosticError("unexpected update download size")
	}
	if err := os.MkdirAll(s.root, 0700); err != nil {
		return "", err
	}
	dir, err := os.MkdirTemp(s.root, "download-")
	if err != nil {
		return "", err
	}
	defer func() {
		if err != nil {
			_ = os.RemoveAll(dir)
		}
	}()
	staging := filepath.Join(dir, "package.part")
	file, err := os.OpenFile(staging, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return "", err
	}
	defer file.Close()
	hash := sha256.New()
	reader := &progressReader{Reader: io.LimitReader(response.Body, pkg.Size+1), service: s}
	n, err := io.Copy(io.MultiWriter(file, hash), reader)
	if err != nil {
		return "", err
	}
	if n != pkg.Size || !strings.EqualFold("sha256:"+hex.EncodeToString(hash.Sum(nil)), pkg.Digest) {
		return "", diagnosticError("downloaded update failed size or SHA-256 verification")
	}
	if err := file.Close(); err != nil {
		return "", err
	}
	path = filepath.Join(dir, pkg.Name)
	return path, os.Rename(staging, path)
}

type progressReader struct {
	io.Reader
	service *Service
}

func (r *progressReader) Read(buffer []byte) (int, error) {
	n, err := r.Reader.Read(buffer)
	r.service.mu.Lock()
	r.service.state.Downloaded += int64(n)
	r.service.mu.Unlock()
	return n, err
}

func (s *Service) read(ctx context.Context, address string, limit int64) ([]byte, error) {
	response, err := s.get(ctx, address)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(response.Body, limit+1))
	if err != nil || int64(len(payload)) > limit {
		return nil, diagnosticError("invalid update response size")
	}
	return payload, nil
}

func (s *Service) get(ctx context.Context, address string) (*http.Response, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	response, err := s.client.Do(request)
	if err != nil {
		return nil, err
	}
	if response.StatusCode != http.StatusOK {
		response.Body.Close()
		return nil, diagnosticError(fmt.Sprintf("update server returned HTTP %d", response.StatusCode))
	}
	return response, nil
}

func checkRedirect(request *http.Request, via []*http.Request) error {
	if len(via) >= 5 || request.URL.Scheme != "https" || request.URL.Port() != "" || request.URL.User != nil {
		return diagnosticError("invalid update redirect")
	}
	switch request.URL.Hostname() {
	case "github.com", "api.github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com":
		return nil
	default:
		return diagnosticError("unexpected update download host")
	}
}

func (s *Service) reportFailure(code models.ErrorCode, err error) {
	if s.report == nil || err == nil || errors.Is(err, context.Canceled) {
		return
	}
	// Network and filesystem errors can contain signed download URLs or private paths.
	var known diagnosticError
	var network *url.Error
	var timeout net.Error
	var filesystem *os.PathError
	var rename *os.LinkError
	var reason string
	switch {
	case errors.As(err, &known):
		reason = known.Error()
	case errors.Is(err, context.DeadlineExceeded), errors.As(err, &timeout) && timeout.Timeout():
		reason = "request timed out"
	case errors.Is(err, syscall.ENOSPC):
		reason = "not enough free storage"
	case errors.Is(err, os.ErrPermission):
		reason = "access denied"
	case errors.As(err, &filesystem), errors.As(err, &rename):
		reason = "could not read or write the local update file"
	case errors.As(err, &network):
		reason = fmt.Sprintf("network request failed (%T)", network.Err)
	default:
		reason = fmt.Sprintf("unexpected failure (%T)", err)
	}
	s.report(code.String() + ": " + reason)
}

func releaseURL(version string) string {
	return releaseRepository + "/download/v" + version + "/"
}

func packageName(target, version string) string {
	switch target {
	case "linux/amd64":
		return "TunGo-Setup-" + version + "-linux-x86_64.run"
	case "darwin/amd64", "darwin/arm64":
		return "TunGo-Setup-" + version + "-macos-universal.zip"
	case "windows/amd64":
		return "TunGo-Setup-" + version + "-windows-x86_64.exe"
	case "android/arm64":
		return "TunGo-" + version + "-android-arm64.apk"
	default:
		return ""
	}
}

func parseVersion(value string) ([3]int, error) {
	var version [3]int
	if !versionPattern.MatchString(value) {
		return version, diagnosticError("invalid application version")
	}
	for i, part := range strings.Split(value, ".") {
		version[i], _ = strconv.Atoi(part)
	}
	return version, nil
}

func newer(candidate, installed [3]int) bool {
	for i, part := range candidate {
		if part != installed[i] {
			return part > installed[i]
		}
	}
	return false
}

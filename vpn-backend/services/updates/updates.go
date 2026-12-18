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
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"
)

const releaseRepository = "https://github.com/jsCommander/Tungo-UI/releases"
const latestRelease = "https://api.github.com/repos/jsCommander/Tungo-UI/releases/latest"
const maxPackage = 1024 * 1024 * 1024

var versionPattern = regexp.MustCompile(`^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$`)

type releaseAsset struct {
	Name   string `json:"name"`
	State  string `json:"state"`
	Size   int64  `json:"size"`
	Digest string `json:"digest"`
}

type State struct {
	Phase      string `json:"phase"`
	Version    string `json:"version,omitempty"`
	Size       int64  `json:"size,omitempty"`
	Downloaded int64  `json:"downloaded,omitempty"`
	Path       string `json:"path,omitempty"`
}

type Service struct {
	client *http.Client
	root   string
	target string

	mu    sync.Mutex
	state State
	pkg   releaseAsset
}

func New(root string, enabled bool) *Service {
	s := &Service{
		client: &http.Client{Timeout: 45 * time.Minute, CheckRedirect: checkRedirect},
		root:   filepath.Join(root, "updates"),
		target: runtime.GOOS + "/" + runtime.GOARCH,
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

	s.mu.Lock()
	defer s.mu.Unlock()
	switch {
	case err != nil:
		s.state = State{Phase: "check_failed"}
	case release == "":
		s.state = State{Phase: "current"}
	case pkg.Name == "":
		s.state = State{Phase: "manual", Version: release}
	case previous.Phase == "ready" && previous.Version == release && s.pkg == pkg:
		s.state = previous
	default:
		s.state = State{Phase: "available", Version: release, Size: pkg.Size}
	}
	s.pkg = pkg
	return s.state
}

func (s *Service) StartDownload(ctx context.Context) State {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.state.Phase != "available" && s.state.Phase != "download_failed" {
		return s.state
	}
	s.state.Phase = "downloading"
	s.state.Downloaded = 0
	go s.download(ctx, s.state.Version, s.pkg)
	return s.state
}

func (s *Service) VerifyDownload() State {
	s.mu.Lock()
	state, pkg := s.state, s.pkg
	s.mu.Unlock()
	if state.Phase != "ready" {
		return state
	}
	if err := verifyFile(state.Path, pkg); err != nil {
		s.mu.Lock()
		if s.state == state {
			s.state.Phase = "download_failed"
			s.state.Path = ""
		}
		state = s.state
		s.mu.Unlock()
	}
	return state
}

func verifyFile(path string, pkg releaseAsset) error {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() != pkg.Size {
		return errors.New("invalid cached update file")
	}
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	hash := sha256.New()
	n, err := io.Copy(hash, io.LimitReader(file, pkg.Size+1))
	if err != nil || n != pkg.Size || !strings.EqualFold("sha256:"+hex.EncodeToString(hash.Sum(nil)), pkg.Digest) {
		return errors.New("cached update failed integrity verification")
	}
	return nil
}

func (s *Service) check(ctx context.Context, current string) (string, releaseAsset, error) {
	installed, err := parseVersion(current)
	if err != nil {
		return "", releaseAsset{}, err
	}
	var release struct {
		Tag    string         `json:"tag_name"`
		Assets []releaseAsset `json:"assets"`
	}
	raw, err := s.read(ctx, latestRelease, 1024*1024)
	if err != nil {
		return "", releaseAsset{}, err
	}
	if err := json.Unmarshal(raw, &release); err != nil || !strings.HasPrefix(release.Tag, "v") {
		return "", releaseAsset{}, errors.New("invalid GitHub release")
	}
	version := strings.TrimPrefix(release.Tag, "v")
	available, err := parseVersion(version)
	if err != nil {
		return "", releaseAsset{}, err
	}
	if !newer(available, installed) {
		return "", releaseAsset{}, nil
	}
	name := packageName(s.target, version)
	for _, asset := range release.Assets {
		if asset.Name == name && asset.State == "uploaded" && asset.Size > 0 && asset.Size <= maxPackage {
			digest, ok := strings.CutPrefix(asset.Digest, "sha256:")
			decoded, err := hex.DecodeString(digest)
			if ok && err == nil && len(decoded) == sha256.Size {
				return version, asset, nil
			}
		}
	}
	return version, releaseAsset{}, nil
}

func (s *Service) download(ctx context.Context, version string, pkg releaseAsset) {
	path, err := s.save(ctx, version, pkg)
	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil {
		s.state.Phase = "download_failed"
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
		return "", errors.New("unexpected update download size")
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
		return "", errors.New("downloaded update failed integrity verification")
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
		return nil, errors.New("invalid update response size")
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
		return nil, fmt.Errorf("update server returned HTTP %d", response.StatusCode)
	}
	return response, nil
}

func checkRedirect(request *http.Request, via []*http.Request) error {
	if len(via) >= 5 || request.URL.Scheme != "https" || request.URL.Port() != "" || request.URL.User != nil {
		return errors.New("invalid update redirect")
	}
	switch request.URL.Hostname() {
	case "github.com", "api.github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com":
		return nil
	default:
		return errors.New("unexpected update download host")
	}
}

func releaseURL(version string) string {
	return releaseRepository + "/download/v" + version + "/"
}

func packageName(target, version string) string {
	switch target {
	case "linux/amd64":
		return "TunGo-Setup-" + version + "-linux-x86_64.run"
	case "darwin/amd64", "darwin/arm64":
		return "TunGo-" + version + "-macos-universal.pkg"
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
		return version, errors.New("invalid application version")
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

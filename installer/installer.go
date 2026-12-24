// Package installer runs the one-shot desktop installer. The packaging tools
// embed the application archive in the executable; no external archive or
// destination path is accepted from the caller.
package installer

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

const (
	failed     = 1
	damaged    = 2
	running    = 6
	restored   = 7
	rolledBack = 12
	cancelled  = 126
	denied     = 127
)

type event struct {
	Step     string `json:"step"`
	Progress int    `json:"progress"`
	Message  string `json:"message,omitempty"`
	Path     string `json:"path,omitempty"`
	Owner    string `json:"owner,omitempty"`
	Code     int    `json:"code"`
}

type report struct{ out io.Writer }

func (r report) step(name string, percent int, message string) {
	_ = json.NewEncoder(r.out).Encode(event{Step: name, Progress: percent, Message: message})
}

// Only the unelevated launcher reports a final result, after waiting for the
// actual worker exit. A broken pipe or missing result never implies success.
func Main(data []byte, extension bool) int {
	args := os.Args[1:]
	if len(args) == 3 && args[0] == "--worker" {
		if !elevated() || (args[1] != "install" && args[1] != "remove") {
			return denied
		}
		return worker(data, extension, args[1], args[2])
	}
	if len(args) != 1 {
		return failed
	}
	code := failed
	switch args[0] {
	case "--check-package":
		code = damaged
		if z, err := openArchive(data); err == nil {
			if verify(z) == nil {
				code = 0
			}
		}
	case "--install", "--remove":
		if len(data) == 0 && (args[0] != "--remove" || !confirmRemoval()) {
			code = cancelled
		} else if elevated() {
			code = denied
		} else {
			code = launch(strings.TrimPrefix(args[0], "--"))
		}
	default:
		return failed
	}
	_ = json.NewEncoder(os.Stdout).Encode(event{Step: "result", Code: code})
	return code
}

func exitCode(err error) int {
	if err == nil {
		return 0
	}
	var exit *exec.ExitError
	if errors.As(err, &exit) && exit.ExitCode() > 0 {
		return exit.ExitCode()
	}
	return failed
}

func openArchive(data []byte) (*zip.Reader, error) {
	z, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return nil, err
	}
	if len(z.File) == 0 {
		return nil, fs.ErrInvalid
	}
	for _, f := range z.File {
		if !fs.ValidPath(f.Name) || f.Name == "." || strings.ContainsAny(f.Name, "\\:") || !f.Mode().IsRegular() {
			return nil, fs.ErrInvalid
		}
	}
	return z, nil
}

func verify(z *zip.Reader) error {
	for _, f := range z.File {
		if err := copyEntry(f, io.Discard); err != nil {
			return err
		}
	}
	return nil
}

func copyEntry(f *zip.File, w io.Writer) error {
	src, err := f.Open()
	if err != nil {
		return err
	}
	defer src.Close()
	_, err = io.Copy(w, src)
	return err
}

// Only extract regular files into a newly allocated staging directory.
func (r report) extract(z *zip.Reader, dir string) error {
	root, err := os.OpenRoot(dir)
	if err != nil {
		return err
	}
	defer root.Close()
	var total, done uint64
	for _, f := range z.File {
		total += f.UncompressedSize64
	}
	r.step("files", 20, "Extracting application files.")
	last := 20
	for _, f := range z.File {
		name := filepath.FromSlash(f.Name)
		if err := root.MkdirAll(filepath.Dir(name), 0755); err != nil {
			return err
		}
		mode := fs.FileMode(0644)
		if f.Mode().Perm()&0111 != 0 {
			mode = 0755
		}
		out, err := root.OpenFile(name, os.O_CREATE|os.O_WRONLY|os.O_EXCL, mode)
		if err != nil {
			return err
		}
		err = copyEntry(f, out)
		if err = errors.Join(err, out.Close()); err != nil {
			return err
		}
		done += f.UncompressedSize64
		progress := 20 + int(45*done/max(1, total))
		if progress > last {
			r.step("files", progress, "")
			last = progress
		}
	}
	return nil
}

func command(path string, args ...string) error {
	return exec.Command(path, args...).Run()
}

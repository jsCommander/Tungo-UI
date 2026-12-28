// Package errorreport defines the only data allowed on the public upload route.
package errorreport

import (
	"regexp"
	"time"
)

const (
	Path            = "/api/v1/errors"
	MaxCompressed   = 1 << 20
	MaxJSON         = 8 << 20
	MaxEntries      = 20000
	MaxMessageBytes = 512
)

type Report struct {
	ID         string    `json:"report_id"`
	Version    string    `json:"backend_version"`
	AppVersion string    `json:"app_version,omitempty"`
	OS         string    `json:"os"`
	OSVersion  string    `json:"os_version,omitempty"`
	Arch       string    `json:"arch"`
	Model      string    `json:"model,omitempty"`
	Incident   time.Time `json:"incident"`
	Truncated  bool      `json:"truncated,omitempty"`
	Logs       []Entry   `json:"logs"`
}

type Entry struct {
	Time      string `json:"time"`
	Level     string `json:"level"`
	Source    string `json:"source"`
	Component string `json:"component,omitempty"`
	Message   string `json:"message"`
	Profile   int    `json:"profile,omitempty"`
	Run       string `json:"run,omitempty"`
	Session   string `json:"session,omitempty"`
	Request   string `json:"request,omitempty"`
}

var uuid = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
var label = regexp.MustCompile(`^[a-zA-Z0-9_@. +()-]{0,96}$`)

func (r Report) Valid() bool {
	if !uuid.MatchString(r.ID) || r.Incident.IsZero() || r.Version == "" || r.Arch == "" || len(r.Logs) > MaxEntries {
		return false
	}
	switch r.OS {
	case "linux", "android", "darwin", "windows":
	default:
		return false
	}
	for _, s := range []string{r.Version, r.AppVersion, r.Arch, r.OSVersion, r.Model} {
		if !label.MatchString(s) {
			return false
		}
	}
	hasError := false
	for _, l := range r.Logs {
		if _, err := time.Parse(time.RFC3339Nano, l.Time); err != nil {
			return false
		}
		switch l.Level {
		case "error":
			hasError = true
		case "debug", "info", "warn":
		default:
			return false
		}
		switch l.Source {
		case "UI", "SERVICE", "CORE", "IPC", "OTHER":
		default:
			return false
		}
		for _, s := range []string{l.Component, l.Run, l.Session, l.Request} {
			if !label.MatchString(s) {
				return false
			}
		}
		if len(l.Message) > MaxMessageBytes || l.Profile < 0 {
			return false
		}
	}
	return hasError
}

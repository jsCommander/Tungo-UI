package models

const MaxJournalQueryLimit = 5000

type JournalEntry struct {
	ID        int64  `json:"id,omitempty"`
	ClientID  string `json:"client_id,omitempty"`
	Time      string `json:"time"`
	Level     string `json:"level"`
	Source    string `json:"source"`
	Component string `json:"component,omitempty"`
	Origin    string `json:"origin,omitempty"`
	Message   string `json:"message"`
	// Only set when the incident collector needs a different copy after restart.
	ReportMessage string `json:"-"`
	ProfileName   string `json:"profile_name,omitempty"`
	SessionID     string `json:"session_id,omitempty"`
	BackendRunID  string `json:"backend_run_id,omitempty"`
	RequestID     string `json:"request_id,omitempty"`
}

type JournalQuery struct {
	Period       string   `json:"period"`
	BeforeID     int64    `json:"before_id"`
	Limit        int      `json:"limit"`
	Search       string   `json:"search"`
	Source       string   `json:"source"`
	Level        string   `json:"level"`
	Sources      []string `json:"sources"`
	Levels       []string `json:"levels"`
	Component    string   `json:"component"`
	BackendRunID string   `json:"backend_run_id"`
	SessionID    string   `json:"session_id"`
	From         string   `json:"from"`
	Until        string   `json:"until"`
}

type JournalPage struct {
	Entries      []JournalEntry `json:"entries"`
	Unsaved      []JournalEntry `json:"unsaved,omitempty"`
	NextBeforeID int64          `json:"next_before_id"`
	HasMore      bool           `json:"has_more"`
}

// ClientEvent carries a known event code and optional version or failure
// details. It never contains the export contents.
type ClientEvent struct {
	ID     string `json:"id"`
	Code   string `json:"code"`
	Detail string `json:"detail,omitempty"`
}

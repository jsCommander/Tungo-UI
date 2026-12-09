package models

type AppView struct {
	Version      string                `json:"version"`
	Profiles     []VPNProfileSummary   `json:"profiles"`
	Snapshot     VPNConnectionSnapshot `json:"snapshot"`
	Logs         []LogEntry            `json:"logs,omitempty"`
	LogRevision  uint64                `json:"log_revision"`
	JournalError string                `json:"journal_error"`
	Routing      AppRoutingView        `json:"routing"`
	Settings     AppSettings           `json:"settings"`
}

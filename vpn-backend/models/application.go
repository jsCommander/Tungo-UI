package models

type AppView struct {
	Version         string              `json:"version"`
	Profiles        []VPNProfileSummary `json:"profiles"`
	Snapshot        AppConnectionView   `json:"snapshot"`
	JournalRevision uint64              `json:"journal_revision"`
	JournalReset    uint64              `json:"journal_reset"`
	JournalError    *ErrorCode          `json:"journal_error"`
	Routing         AppRoutingView      `json:"routing"`
	Settings        AppSettings         `json:"settings"`
}

type AppConnectionView struct {
	VPNConnectionSnapshot
	Error *ErrorCode `json:"last_error"`
}

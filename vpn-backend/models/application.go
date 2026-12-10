package models

type AppView struct {
	Version         string                `json:"version"`
	Profiles        []VPNProfileSummary   `json:"profiles"`
	Snapshot        VPNConnectionSnapshot `json:"snapshot"`
	JournalRevision uint64                `json:"journal_revision"`
	JournalReset    uint64                `json:"journal_reset"`
	JournalError    string                `json:"journal_error"`
	Routing         AppRoutingView        `json:"routing"`
	Settings        AppSettings           `json:"settings"`
}

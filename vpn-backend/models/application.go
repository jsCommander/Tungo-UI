package models

type ReportCounts struct {
	Pending   int64 `json:"pending"`
	Delivered int64 `json:"delivered"`
}

type AppView struct {
	Reports         *ReportCounts       `json:"reports"`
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

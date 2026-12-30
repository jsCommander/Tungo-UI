package models

type ReportCounts struct {
	Pending   int64 `json:"pending"`
	Delivered int64 `json:"delivered"`
}

type JournalStatus struct {
	Revision uint64     `json:"revision"`
	Reset    uint64     `json:"reset"`
	Error    *ErrorCode `json:"error,omitempty"`
}

type AppConnectionView struct {
	VPNConnectionSnapshot
	Error *ErrorCode `json:"last_error"`
}

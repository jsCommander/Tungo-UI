package models

type LogEntry struct {
	ID          int64  `json:"id,omitempty"`
	ClientID    string `json:"client_id,omitempty"`
	Time        string `json:"time"`
	Level       string `json:"level"`
	Source      string `json:"source"`
	Component   string `json:"component,omitempty"`
	Message     string `json:"message"`
	ProfileName string `json:"profile_name,omitempty"`
	SessionID   string `json:"session_id,omitempty"`
}

type LogQuery struct {
	BeforeID int64  `json:"before_id"`
	Limit    int    `json:"limit"`
	Search   string `json:"search"`
	Source   string `json:"source"`
}

type LogPage struct {
	Entries      []LogEntry `json:"entries"`
	NextBeforeID int64      `json:"next_before_id"`
	HasMore      bool       `json:"has_more"`
}

// ClientEvent contains a known event code, not arbitrary text or configurations.
type ClientEvent struct {
	ID   string `json:"id"`
	Code string `json:"code"`
}

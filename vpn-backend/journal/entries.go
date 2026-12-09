// Package journal filters core logs and keeps the application's visible journal.
package journal

import "time"

type Entry struct {
	Time        string `json:"time"`
	Level       string `json:"level"`
	Source      string `json:"source"`
	Component   string `json:"component,omitempty"`
	Message     string `json:"message"`
	ProfileName string `json:"profile_name,omitempty"`
	SessionID   string `json:"session_id,omitempty"`
}

func NewEntry(level, message string) Entry {
	return Entry{Time: time.Now().UTC().Format(time.RFC3339Nano), Level: level, Source: "SERVICE", Message: message}
}

// Buffer is owned by the connection controller, which serializes its access.
type Buffer struct {
	entries []Entry
}

func (b *Buffer) Append(entry Entry) {
	b.entries = append(b.entries, entry)
	if len(b.entries) > 500 {
		b.entries = b.entries[len(b.entries)-500:]
	}
}

func (b *Buffer) Entries() []Entry { return append([]Entry{}, b.entries...) }
func (b *Buffer) Clear()           { b.entries = []Entry{} }

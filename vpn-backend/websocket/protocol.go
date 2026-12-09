// Package websocket is this application's WebSocket/JSON control protocol.
// The VPN library neither imports this package nor knows its message format.
package websocket

import "encoding/json"

const (
	Version       = 1
	MaxPayload    = 4 << 20
	QueueCapacity = 32
)

type Message struct {
	Type    string          `json:"type"`
	ID      uint64          `json:"id,omitempty"`
	Command string          `json:"command"`
	Status  string          `json:"status,omitempty"`
	Body    json.RawMessage `json:"body"`
}

// Manifest is stored in the user's private runtime directory. Token is a
// capability: never put it in URLs, command lines, logs, or UI state events.
type Manifest struct {
	APIVersion int    `json:"api_version"`
	Endpoint   string `json:"endpoint"`
	Token      string `json:"token"`
}

package vpnconnection

import (
	"encoding/json"
	"net"
	"testing"
)

func TestServiceProbe(t *testing.T) {
	for _, response := range []string{"current", "old", "malformed"} {
		t.Run(response, func(t *testing.T) {
			client, server := net.Pipe()
			defer server.Close()
			result := make(chan error, 1)
			go func() { result <- ProbeService(client) }()
			var request json.RawMessage
			if err := json.NewDecoder(server).Decode(&request); err != nil {
				t.Fatal(err)
			}
			switch response {
			case "current":
				if handled, err := AnswerProbe(server, request); !handled || err != nil {
					t.Fatalf("probe rejected: %v", err)
				}
			case "old":
				_ = json.NewEncoder(server).Encode("other-version")
			case "malformed":
				_ = json.NewEncoder(server).Encode(1)
			}
			if err := <-result; (err == nil) != (response == "current") {
				t.Fatalf("unexpected probe result: %v", err)
			}
		})
	}
}

func TestProbeDoesNotConsumeVPNConfiguration(t *testing.T) {
	if handled, err := AnswerProbe(nil, json.RawMessage(`{"name":"example"}`)); handled || err != nil {
		t.Fatal("profile treated as service probe")
	}
}

func TestSessionChecksVersionBeforeProfile(t *testing.T) {
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	result := make(chan error, 1)
	go func() {
		err := BeginSession(client)
		if err == nil {
			err = json.NewEncoder(client).Encode("fixture")
		}
		client.Close()
		result <- err
	}()
	raw, err := ReadSession(server, json.NewDecoder(server))
	if err != nil || string(raw) != `"fixture"` {
		t.Fatalf("session handshake failed: %v", err)
	}
	if err := <-result; err != nil {
		t.Fatal(err)
	}
}

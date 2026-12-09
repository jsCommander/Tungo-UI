package models_test

import (
	"encoding/json"
	"strings"
	"testing"

	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

func TestFullProfileCannotAccidentallyBeSerializedIntoUIState(t *testing.T) {
	profile := models.VPNProfile{
		Summary:       models.VPNProfileSummary{ID: "profile", Name: "Public name"},
		Configuration: vpn.Configuration{ClientPrivateKey: []byte("private-fixture-do-not-copy")},
	}
	raw, err := json.Marshal(profile)
	if err != nil || string(raw) != "{}" {
		t.Fatal("full profile is serializable", err)
	}
	raw, err = json.Marshal(profile.Summary)
	if err != nil || !strings.Contains(string(raw), "Public name") || strings.Contains(string(raw), "PrivateKey") {
		t.Fatal("summary contract incorrect")
	}
}

// Package testprofile supplies deterministic, non-secret test data only.
package testprofile

import (
	"crypto/mlkem"
	"encoding/json"
	"testing"
)

func JSON(t testing.TB) []byte {
	t.Helper()
	key, err := mlkem.NewDecapsulationKey1024(make([]byte, mlkem.SeedSize))
	if err != nil {
		t.Fatal(err)
	}
	public := key.EncapsulationKey().Bytes()
	raw, err := json.Marshal(map[string]any{
		"ClientID": 1, "Protocol": "wss",
		"ClientMLKEMPrivateKey": key.Bytes(), "ClientMLKEMPublicKey": public,
		"ServerMLKEMPublicKey": public, "PresharedKey": make([]byte, 32),
		"WSSettings": map[string]any{
			"TunName": "tun0", "Server": map[string]string{"Domain": "example.invalid"},
			"Port": 443, "IPv4Subnet": "10.42.0.0/24", "DialTimeout": "5s",
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

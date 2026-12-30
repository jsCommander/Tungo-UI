// Package testprofile supplies deterministic, non-secret test data only.
package testprofile

import (
	"cmp"
	"crypto/mlkem"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func JSON(t testing.TB) []byte {
	t.Helper()
	raw, err := (Profile{}).JSON()
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

// Profile generates disposable import data. Equal server numbers intentionally
// identify the same profile, even when the display name or protocol changes.
type Profile struct {
	Name     string `json:"name"`
	Protocol string `json:"protocol"`
	Domain   string `json:"domain"`
	Port     int    `json:"port"`
	Server   uint64 `json:"server"`
}

func (p Profile) JSON() ([]byte, error) {
	protocol := strings.ToLower(cmp.Or(p.Protocol, "wss"))
	field := map[string]string{"wss": "WSSettings", "udp": "UDPSettings", "tcp": "TCPSettings"}[protocol]
	if field == "" {
		return nil, fmt.Errorf("unsupported test transport")
	}
	port := map[string]int{"wss": 443, "udp": 9090, "tcp": 8080}[protocol]
	seed := make([]byte, mlkem.SeedSize)
	key, err := mlkem.NewDecapsulationKey1024(seed)
	if err != nil {
		return nil, err
	}
	binary.BigEndian.PutUint64(seed, p.Server)
	server, err := mlkem.NewDecapsulationKey1024(seed)
	if err != nil {
		return nil, err
	}
	public := key.EncapsulationKey().Bytes()
	return json.Marshal(map[string]any{
		"ClientID": 1, "Protocol": protocol,
		"ClientMLKEMPrivateKey": key.Bytes(), "ClientMLKEMPublicKey": public,
		"ServerMLKEMPublicKey": server.EncapsulationKey().Bytes(), "PresharedKey": make([]byte, 32),
		field: map[string]any{
			"TunName": "tun0", "Server": map[string]string{"Domain": cmp.Or(p.Domain, "example.invalid")},
			"Port": cmp.Or(p.Port, port), "IPv4Subnet": "10.42.0.0/24", "DialTimeout": "5s",
		},
	})
}

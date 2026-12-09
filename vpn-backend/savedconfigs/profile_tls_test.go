package savedconfigs

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"math/big"
	"strings"
	"testing"
	"time"

	clientconfig "tungo/vpn"
)

func TestPrivateCAProfilePersistsWithoutExposingConfiguration(t *testing.T) {
	public, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(1), IsCA: true, BasicConstraintsValid: true,
		KeyUsage: x509.KeyUsageCertSign, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour),
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, public, private)
	if err != nil {
		t.Fatal(err)
	}
	conf, err := clientconfig.Decode(fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	conf.WSSRootCA = string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}))
	conf.WSSettings.Server = clientconfig.Host{IPv4: "192.0.2.10"}
	conf.WSSettings.Port = 8443
	raw, err := json.Marshal(conf)
	if err != nil {
		t.Fatal(err)
	}
	directory := t.TempDir()
	store, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	profile, err := store.Import("IP-only WSS", raw)
	if err != nil {
		t.Fatal(err)
	}
	reopened, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	restored, err := reopened.Configuration(profile.ID)
	if err != nil || restored.WSSRootCA != conf.WSSRootCA {
		t.Fatal("profile lost its private CA after restart", err)
	}
	metadata, err := json.Marshal(reopened.List())
	if err != nil || strings.Contains(string(metadata), "CERTIFICATE") || strings.Contains(string(metadata), "Key") {
		t.Fatal("metadata exposed full configuration", err)
	}
	if profile.Endpoint != "wss://192.0.2.10:8443/ws" {
		t.Fatalf("wrong IP endpoint: %s", profile.Endpoint)
	}
}

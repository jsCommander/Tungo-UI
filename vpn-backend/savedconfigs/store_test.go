package savedconfigs

import (
	"crypto/ecdh"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func fixtureJSON(t *testing.T) []byte {
	t.Helper()
	private := make([]byte, 32)
	private[0] = 7
	key, err := ecdh.X25519().NewPrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	public := base64.StdEncoding.EncodeToString(key.PublicKey().Bytes())
	return []byte(`{"ClientID":1,"Protocol":"wss","ClientPrivateKey":"` +
		base64.StdEncoding.EncodeToString(private) + `","ClientPublicKey":"` + public +
		`","X25519PublicKey":"` + public + `","WSSettings":{"TunName":"tun0","Server":{"Domain":"example.invalid"},"Port":443,"IPv4Subnet":"10.42.0.0/24","DialTimeout":"5s"}}`)
}

func TestProfilesPersistWithoutExposingSecrets(t *testing.T) {
	dir := t.TempDir()
	store, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	raw := fixtureJSON(t)
	info, err := store.Import("Example", raw)
	if err != nil {
		t.Fatal(err)
	}
	if info.ID == "" || info.Name != "Example" || info.Endpoint != "wss://example.invalid:443/ws" {
		t.Fatalf("unexpected metadata: %+v", info)
	}
	encoded, _ := json.Marshal(store.List())
	if strings.Contains(string(encoded), "Key") || strings.Contains(string(encoded), "ClientID") {
		t.Fatal("metadata exposes configuration")
	}
	fileInfo, err := os.Stat(filepath.Join(dir, "profiles.json"))
	if err != nil || fileInfo.Mode().Perm() != 0600 {
		t.Fatal("profiles must be private")
	}
	loaded, err := Open(dir)
	if err != nil || len(loaded.List()) != 1 || loaded.List()[0].ID != info.ID {
		t.Fatal("profile did not survive restart", err)
	}
	if _, err := loaded.Import("Duplicate", raw); err == nil {
		t.Fatal("duplicate identity accepted")
	}
	if err := loaded.Delete(info.ID); err != nil {
		t.Fatal(err)
	}
	loaded, err = Open(dir)
	if err != nil || len(loaded.List()) != 0 {
		t.Fatal("deletion did not persist", err)
	}
}

func TestRejectedImportsDoNotMutateStoreOrEchoInput(t *testing.T) {
	store, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for _, raw := range [][]byte{[]byte(`{"private":"do-not-echo-this"`), []byte(`null`), []byte(strings.Repeat("x", MaxImportBytes+1)), []byte(strings.ReplaceAll(string(fixtureJSON(t)), `"wss"`, `"udp"`))} {
		_, err := store.Import("test", raw)
		if err == nil || strings.Contains(err.Error(), "do-not-echo") {
			t.Fatal("unsafe rejection", err)
		}
		if len(store.List()) != 0 {
			t.Fatal("rejection created a profile")
		}
	}
}

func TestCorruptAndInsecureStorageAreNotOverwritten(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "profiles.json")
	data := []byte("broken fixture")
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := Open(dir); err == nil {
		t.Fatal("corrupt store accepted")
	}
	actual, _ := os.ReadFile(path)
	if string(actual) != string(data) {
		t.Fatal("corrupt file overwritten")
	}
	if err := os.Chmod(path, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := Open(dir); err == nil {
		t.Fatal("world-readable secret store accepted")
	}
	link := filepath.Join(t.TempDir(), "link")
	if err := os.Symlink(dir, link); err != nil {
		t.Fatal(err)
	}
	if _, err := Open(link); err == nil {
		t.Fatal("symlink storage accepted")
	}
}

func TestDNSCannotInjectScutilCommands(t *testing.T) {
	var config map[string]any
	if err := json.Unmarshal(fixtureJSON(t), &config); err != nil {
		t.Fatal(err)
	}
	settings := config["WSSettings"].(map[string]any)
	settings["IPv6Subnet"] = "fd42::/64"
	settings["DNSv6"] = []string{"fe80::1%zone\nremove Setup:/Network"}
	raw, _ := json.Marshal(config)
	if _, err := Decode(raw); err == nil {
		t.Fatal("DNS command injection accepted")
	}
}

package models

import (
	"encoding/json"
	"testing"
)

func TestPublicErrorNumbers(t *testing.T) {
	keys := make(map[int]string, len(publicErrorNumbers))
	for key, code := range publicErrorNumbers {
		if level := code / 100; level != 2 && level != 4 && level != 5 && level != 6 {
			t.Errorf("%s: code %d is outside the backend ranges", key, code)
		}
		if previous, exists := keys[code]; exists {
			t.Errorf("%s and %s share code %d", previous, key, code)
		}
		keys[code] = key
	}
}

func TestLegacySessionErrorHasNumericPublicCode(t *testing.T) {
	var legacy AppError
	if err := json.Unmarshal([]byte(`{"code":"connection_timeout","message":"internal detail"}`), &legacy); err != nil {
		t.Fatal(err)
	}
	wire, err := json.Marshal(legacy.CodeOnly())
	if err != nil || string(wire) != `{"code":501}` {
		t.Fatalf("public legacy error = %s, %v; want only code 501", wire, err)
	}
}

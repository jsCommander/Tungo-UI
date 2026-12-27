package main

import (
	"bytes"
	"compress/gzip"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"tungo-app/internal/errorreport"
)

func TestPrivateIngest(t *testing.T) {
	db, err := openStore(filepath.Join(t.TempDir(), "reports.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	handler := &collector{db: db}
	body := `{"report_id":"51d41f81-8f66-45db-a055-1e9579cb62b3","backend_version":"0.4.11","incident":"2026-12-27T14:00:00Z","os":"android","arch":"arm64","logs":[{"source":"UI","time":"2026-12-27T14:00:00Z","level":"error","message":"Engine error"}]}`
	request := func(method, text string, want int) {
		t.Helper()
		var data bytes.Buffer
		z := gzip.NewWriter(&data)
		z.Write([]byte(text))
		z.Close()
		r := httptest.NewRequest(method, errorreport.Path, &data)
		r.Header.Set("Content-Encoding", "gzip")
		r.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != want || w.Body.Len() != 0 {
			t.Fatalf("HTTP %d, want %d", w.Code, want)
		}
	}
	request("GET", "", 405)
	request("POST", strings.Replace(body, "error", "warn", 1), 400)
	request("POST", strings.Replace(body, "{", `{"profile_name":"secret",`, 1), 400)
	request("POST", strings.Repeat("x", errorreport.MaxJSON+1), 413)
	request("POST", body, 204)
	request("POST", body, 204)
	var count int
	if err = db.QueryRow("SELECT COUNT(*) FROM error_reports").Scan(&count); err != nil || count != 1 {
		t.Fatal("Report missing or duplicated", err)
	}
}

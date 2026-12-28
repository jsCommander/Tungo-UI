// The collector listens on loopback behind the site's HTTPS reverse proxy.
package main

import (
	"bytes"
	"compress/gzip"
	"database/sql"
	"encoding/json"
	"flag"
	"io"
	"log"
	"net/http"
	"os"
	"sync"
	"time"

	_ "modernc.org/sqlite"
	"tungo-app/internal/errorreport"
)

func openStore(path string) (*sql.DB, error) {
	// Apply the page cap on every new connection (1 GiB at 4 KiB/page).
	db, err := sql.Open("sqlite", path+"?_pragma=max_page_count(262144)&_pragma=secure_delete(ON)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`PRAGMA busy_timeout=3000;
		CREATE TABLE IF NOT EXISTS error_reports(
			report_id TEXT PRIMARY KEY NOT NULL, received_at INTEGER NOT NULL, payload TEXT NOT NULL,
			processed_at INTEGER);
		CREATE INDEX IF NOT EXISTS reports_by_date ON error_reports(received_at);`)
	if err == nil {
		var migrated bool
		err = db.QueryRow(`SELECT EXISTS(SELECT 1 FROM pragma_table_info('error_reports') WHERE name='processed_at')`).Scan(&migrated)
		if err == nil && !migrated {
			_, err = db.Exec(`ALTER TABLE error_reports ADD COLUMN processed_at INTEGER`)
		}
	}
	if err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

type collector struct {
	db         *sql.DB
	mu         sync.Mutex
	window     time.Time
	count      int
	processing sync.Mutex
}

// Bound work without keeping any client addresses.
func (c *collector) allow() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if time.Since(c.window) >= time.Minute {
		c.window = time.Now()
		c.count = 0
	}
	c.count++
	return c.count <= 60
}

func (c *collector) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != errorreport.Path || r.URL.RawQuery != "" {
		w.WriteHeader(404)
		return
	}
	if r.Method != "POST" {
		w.WriteHeader(405)
		return
	}
	if !c.allow() {
		w.WriteHeader(429)
		return
	}
	if r.Header.Get("Content-Type") != "application/json" || r.Header.Get("Content-Encoding") != "gzip" {
		w.WriteHeader(415)
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, errorreport.MaxCompressed))
	if err != nil {
		w.WriteHeader(413)
		return
	}
	if !c.processing.TryLock() {
		w.WriteHeader(429)
		return
	}
	defer c.processing.Unlock()
	z, err := gzip.NewReader(bytes.NewReader(data))
	if err != nil {
		w.WriteHeader(400)
		return
	}
	defer z.Close()
	raw, err := io.ReadAll(io.LimitReader(z, errorreport.MaxJSON+1))
	if len(raw) > errorreport.MaxJSON {
		w.WriteHeader(413)
		return
	}
	if err != nil {
		w.WriteHeader(400)
		return
	}
	var report errorreport.Report
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&report) != nil || dec.Decode(new(any)) != io.EOF || !report.Valid() {
		w.WriteHeader(400)
		return
	}
	clean, err := json.Marshal(report)
	if err != nil || len(clean) > errorreport.MaxJSON {
		w.WriteHeader(413)
		return
	}
	_, err = c.db.ExecContext(r.Context(), `INSERT INTO error_reports(report_id,received_at,payload) VALUES(?,?,?) ON CONFLICT(report_id) DO NOTHING`, report.ID, time.Now().Unix(), string(clean))
	if err != nil {
		w.WriteHeader(503)
		return
	}
	w.WriteHeader(204)
}

func main() {
	path := flag.String("db", "reports.db", "private SQLite path")
	flag.Parse()
	f, err := os.OpenFile(*path, os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		log.Fatal("Cannot create report storage")
	}
	f.Close()
	db, err := openStore(*path)
	if err != nil {
		log.Fatal("Cannot initialize report storage")
	}
	defer db.Close()
	go func() {
		ticker := time.NewTicker(24 * time.Hour)
		defer ticker.Stop()
		for {
			for {
				result, err := db.Exec(`DELETE FROM error_reports WHERE rowid IN (
					SELECT rowid FROM error_reports WHERE received_at < ? LIMIT 8)`, time.Now().Add(-30*24*time.Hour).Unix())
				if err != nil {
					log.Print("Report retention cleanup failed")
					break
				}
				if n, _ := result.RowsAffected(); n < 8 {
					break
				}
			}
			<-ticker.C
		}
	}()
	s := http.Server{Addr: "127.0.0.1:8787", Handler: &collector{db: db}, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 20 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16384}
	log.Fatal(s.ListenAndServe())
}

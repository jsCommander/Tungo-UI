package database

import (
	"context"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
)

func TestJournalPruningKeepsLatestTenThousandEntries(t *testing.T) {
	directory := t.TempDir()
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	timestamp := time.Now().UTC().Format(time.RFC3339Nano)
	// Seed only this isolated fixture in one statement, without exercising the
	// per-event retention path ten thousand times.
	if err := db.db.WithContext(ctx).Exec(`WITH RECURSIVE seq(id) AS (
		SELECT 1 UNION ALL SELECT id + 1 FROM seq WHERE id < ?
	) INSERT INTO log_entries
		(id,time,level,source,component,message,search_text,profile_name,session_id)
		SELECT id,?,'info','SERVICE','','fixture','fixture','','' FROM seq`,
		MaxLogEntries+1, timestamp).Error; err != nil {
		t.Fatal(err)
	}
	saved, err := db.AppendLog(models.LogEntry{Time: timestamp, Level: "info", Source: "SERVICE", Message: "latest"})
	if err != nil || saved.ID != MaxLogEntries+2 {
		t.Fatal("append after existing history failed", err)
	}
	var count int64
	if err := db.db.WithContext(ctx).Table("log_entries").Count(&count).Error; err != nil || count != MaxLogEntries {
		t.Fatal("journal count limit was not enforced", err)
	}
	var oldest int64
	if err := db.db.WithContext(ctx).Table("log_entries").Select("MIN(id)").Scan(&oldest).Error; err != nil || oldest != 3 {
		t.Fatal("retention pruned the wrong end of the journal", err)
	}
}

package database

import (
	"context"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
)

func TestJournalKeepsHistoryBeyondTenThousandEntries(t *testing.T) {
	directory := t.TempDir()
	db, err := Open(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	timestamp := time.Now().UTC().Format(time.RFC3339Nano)
	const seededEntries = 10001
	if err := db.db.WithContext(ctx).Exec(`WITH RECURSIVE seq(id) AS (
		SELECT 1 UNION ALL SELECT id + 1 FROM seq WHERE id < ?
	) INSERT INTO journal_entries
		(id,time,level,source,component,message,search_text,profile_name,session_id)
		SELECT id,?,'info','SERVICE','','fixture','fixture','','' FROM seq`,
		seededEntries, timestamp).Error; err != nil {
		t.Fatal(err)
	}
	saved, err := db.AppendJournalEntry(models.JournalEntry{Time: timestamp, Level: "info", Source: "SERVICE", Message: "latest"})
	if err != nil || saved.ID != seededEntries+1 {
		t.Fatal("append after existing history failed", err)
	}
	var count int64
	if err := db.db.WithContext(ctx).Table("journal_entries").Count(&count).Error; err != nil || count != seededEntries+1 {
		t.Fatal("append unexpectedly removed journal entries", err)
	}
	var oldest int64
	if err := db.db.WithContext(ctx).Table("journal_entries").Select("MIN(id)").Scan(&oldest).Error; err != nil || oldest != 1 {
		t.Fatal("append removed the oldest journal entry", err)
	}
}

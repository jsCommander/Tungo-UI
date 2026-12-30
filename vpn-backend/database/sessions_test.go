package database

import (
	"context"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
)

func TestRecoveryRequiresMatchingRequestAndConsumesItOnce(t *testing.T) {
	for _, scenario := range []string{"interrupted", "disconnecting", "deleted", "different profile", "finished"} {
		t.Run(scenario, func(t *testing.T) {
			dir := t.TempDir()
			reopen := func() *Database {
				t.Helper()
				db, err := Open(dir)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { db.Close() })
				return db
			}
			db := reopen()
			if err := db.db.Exec(`INSERT INTO profiles(id,name,endpoint,transport,configuration,identity,position)
				VALUES ('p','fixture','','udp',x'00',x'01',0)`).Error; err != nil {
				t.Fatal(err)
			}
			record := models.VPNSessionRecord{ID: "original", ProfileID: "p", State: models.Connecting}
			if scenario == "different profile" {
				record.ProfileID = "another"
			}
			if scenario == "finished" {
				record.EndedAt = time.Now().UTC().Format(time.RFC3339Nano)
			}
			if err := db.SaveSession(record); err != nil {
				t.Fatal(err)
			}
			if err := db.SaveVPNRequest("p"); err != nil {
				t.Fatal(err)
			}
			if scenario == "disconnecting" {
				if err := db.SaveVPNRequest(""); err != nil {
					t.Fatal(err)
				}
				var row struct {
					VPNRequested bool
					ProfileID    string
				}
				if err := db.db.Table("vpn_intent").Take(&row).Error; err != nil || row.VPNRequested || row.ProfileID != "p" {
					t.Fatal("disconnect must clear only the request", err)
				}
			}
			if scenario == "deleted" {
				// Simulate a legacy database missing an active profile.
				if err := db.db.Exec("DELETE FROM profiles WHERE id='p'").Error; err != nil {
					t.Fatal(err)
				}
			}
			db.Close()
			db = reopen()
			want := ""
			if scenario == "interrupted" {
				want = "p"
			}
			if got := db.RecoveryProfileOnOpen(); got != want {
				t.Fatalf("recovery profile %q, want %q", got, want)
			}
			// A second interruption before the new tunnel reaches connected.
			if err := db.SaveSession(models.VPNSessionRecord{ID: "retry", ProfileID: "p", State: models.Connecting}); err != nil {
				t.Fatal(err)
			}
			db.Close()
			if reopen().RecoveryProfileOnOpen() != "" {
				t.Fatal("recovery request survived a failed recovery")
			}
		})
	}
}

func TestSessionJSONKeepsBlobAndNullStorage(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	record := models.VPNSessionRecord{ID: "fixture", State: models.Connected}
	for _, failure := range []*models.AppError{nil, models.NewError("fixture", "Safe failure")} {
		record.Error = failure
		if err := db.SaveSession(record); err != nil {
			t.Fatal(err)
		}
		var types struct{ Stats, Error string }
		if err := db.db.WithContext(ctx).Table("vpn_sessions").
			Select("typeof(stats) AS stats, typeof(error) AS error").Where("id = ?", record.ID).
			Scan(&types).Error; err != nil {
			t.Fatal(err)
		}
		expectedErrorType := "null"
		if failure != nil {
			expectedErrorType = "blob"
		}
		if types.Stats != "blob" || types.Error != expectedErrorType {
			t.Fatalf("changed SQLite value types: stats=%s error=%s", types.Stats, types.Error)
		}
	}
}

func TestSessionRetentionPrunesOnlyCompletedHistory(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	timestamp := time.Now().UTC().Format(time.RFC3339Nano)
	if err := db.db.WithContext(ctx).Exec(`WITH RECURSIVE seq(id) AS (
		SELECT 1 UNION ALL SELECT id + 1 FROM seq WHERE id < 1001
	) INSERT INTO vpn_sessions(id,profile_id,profile_name,started_at,ended_at,state,stats)
		SELECT printf('%04d',id),'fixture','Fixture',?,?,'disconnected',CAST('{}' AS BLOB) FROM seq`,
		timestamp, timestamp).Error; err != nil {
		t.Fatal(err)
	}
	active := models.VPNSessionRecord{ID: "unfinished", StartedAt: timestamp, State: models.Connected}
	if err := db.SaveSession(active); err != nil {
		t.Fatal(err)
	}
	var complete int64
	if err := db.db.WithContext(ctx).Table("vpn_sessions").Where("ended_at <> ?", "").Count(&complete).Error; err != nil || complete != 1000 {
		t.Fatal("completed history was not bounded", err)
	}
	var count int64
	if err := db.db.WithContext(ctx).Table("vpn_sessions").Where("id = ?", active.ID).Count(&count).Error; err != nil || count != 1 {
		t.Fatal("retention removed an unfinished session", err)
	}
	if err := db.db.WithContext(ctx).Table("vpn_sessions").Where("id = ?", "0001").Count(&count).Error; err != nil || count != 0 {
		t.Fatal("retention did not remove the oldest tied session", err)
	}
}

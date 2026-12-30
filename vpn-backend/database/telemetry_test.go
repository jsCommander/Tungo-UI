package database

import (
	"errors"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
)

func TestTelemetryOffForMissingChoiceAfterUpgrade(t *testing.T) {
	dir := t.TempDir()
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	// Simulate a previous build with automatic delivery but no saved choice.
	if err := db.db.Exec(`UPDATE telemetry_delivery SET enabled=1;
		INSERT INTO telemetry_outbox(error_id,report_id,payload) VALUES(10,'old',x'01')`).Error; err != nil {
		t.Fatal(err)
	}
	db.Close()
	db, err = Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.AppendJournalEntry(models.JournalEntry{Time: utils.UTCTimestamp(time.Now().Add(time.Second)), Source: "SERVICE", Level: "error"}); err != nil {
		t.Fatal(err)
	}
	if packet, err := db.NextDelivery(t.Context()); err != nil || packet.ReportID != "" {
		t.Fatal("Missing choice must block delivery", err)
	}
	if next, err := db.NextIncident(t.Context()); err != nil || next.ID == 0 || db.ReportCounts().Pending != 1 {
		t.Fatal("Missing choice must preserve local reports and new jobs", err)
	}
}

func TestOutboxMigrationPreservesOnlyUndeliveredReports(t *testing.T) {
	orm := schemaTestDB(t)
	m := schemaMigrator(orm, schemaMigrations(false))
	if err := m.MigrateTo("20261227000001"); err != nil {
		t.Fatal(err)
	}
	db := &Database{db: orm, read: orm}
	for range 4 {
		if err := orm.Exec(`INSERT INTO journal_entries (time,level,source,component,message,search_text,profile_name,session_id)
			VALUES (?, 'error', 'SERVICE', '', '', '', '', '')`, utils.UTCTimestamp(time.Now().Add(time.Second))).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := orm.Exec(`UPDATE telemetry_delivery SET delivered_through_id=1, through_id=3,
		report_id='original',payload=x'010203'`).Error; err != nil {
		t.Fatal(err)
	}
	if err := m.Migrate(); err != nil {
		t.Fatal(err)
	}
	ctx := t.Context()
	packet, err := db.NextDelivery(ctx)
	if err != nil || packet.ReportID != "original" || string(packet.Payload) != "\x01\x02\x03" {
		t.Fatal("Original upload lost", err)
	}
	next, err := db.NextIncident(ctx)
	if err != nil || next.ID != 4 {
		t.Fatal("Wrong jobs after migration", next.ID, err)
	}
	if err := m.RollbackLast(); err != nil {
		t.Fatal(err)
	}
	if err := m.RollbackLast(); err != nil {
		t.Fatal(err)
	}
	if err := m.RollbackLast(); err == nil {
		t.Fatal("Rollback would discard pending reports")
	}
}

func TestOutboxFullPreservesJobsAndRejectedPackets(t *testing.T) {
	db, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	enabled := true
	if _, err := db.SaveSettings(models.AppSettings{ThemeMode: "system", UIScale: 1, ErrorTelemetryEnabled: &enabled}); err != nil {
		t.Fatal(err)
	}
	ctx := t.Context()
	for range 3 {
		if _, err := db.AppendJournalEntry(models.JournalEntry{Time: utils.UTCTimestamp(time.Now().Add(time.Second)), Source: "SERVICE", Level: "error"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := db.db.Exec("UPDATE telemetry_outbox SET report_id='full',payload=zeroblob(?) WHERE error_id=1", outboxLimit).Error; err != nil {
		t.Fatal(err)
	}
	packet := Delivery{ReportID: "test", Payload: []byte("fixture")}
	if err := db.QueueDelivery(ctx, 2, packet, []int64{2, 3}); !errors.Is(err, ErrOutboxFull) {
		t.Fatal(err)
	}
	if err := db.ConfirmDelivery(ctx, "full"); err != nil {
		t.Fatal(err)
	}
	if err := db.ConfirmDelivery(ctx, "full"); err == nil || db.ReportCounts().Delivered != 1 {
		t.Fatal("Duplicate acknowledgement counted twice")
	}
	if err := db.QueueDelivery(ctx, 2, packet, []int64{2, 3}); err != nil {
		t.Fatal(err)
	}
	if err := db.RejectDelivery(ctx, "test", 413); err != nil {
		t.Fatal(err)
	}
	if counts := db.ReportCounts(); counts.Pending != 0 || counts.Delivered != 1 {
		t.Fatal("Rejected report affected counters", counts)
	}
	var count int64
	if err := db.db.Table("telemetry_outbox").Where("rejected_status=413").Count(&count).Error; err != nil || count != 1 {
		t.Fatal("Rejected packet lost", err)
	}
	if err := db.ClearJournal(); err != nil {
		t.Fatal(err)
	}
	if err := db.db.Table("telemetry_outbox").Count(&count).Error; err != nil || count != 0 {
		t.Fatal("Clear left a packet", err)
	}
}

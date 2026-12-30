package database

import (
	"context"
	"errors"

	"gorm.io/gorm"
	"tungo-app/vpn-backend/models"
)

type Incident struct {
	ID, StartID                   int64
	Time, BackendRunID, StartTime string
}

type Delivery struct {
	ReportID string
	Payload  []byte
}

const outboxLimit = 32 << 20

var ErrOutboxFull = errors.New("telemetry payload limit reached")

// Only the version is metadata. Never include old startup lines in the report.
func (d *Database) InterfaceVersion(ctx context.Context, incident string) string {
	var version string
	d.read.WithContext(ctx).Raw(`SELECT substr(message, length('Interface opened: version=')+1)
		FROM journal_entries WHERE source='UI' AND component='APP'
		AND message LIKE 'Interface opened: version=%' AND julianday(time)<=julianday(?)
		ORDER BY julianday(time) DESC, id DESC LIMIT 1`, incident).Row().Scan(&version)
	return version
}

func setDelivery(tx *gorm.DB, enabled bool) error {
	return tx.Exec("UPDATE telemetry_delivery SET enabled=?", enabled).Error
}

func (d *Database) ReportCounts() *models.ReportCounts {
	ctx, cancel := operation()
	defer cancel()
	var counts models.ReportCounts
	err := d.read.WithContext(ctx).Raw(`SELECT delivered,
		(SELECT count(*) FROM telemetry_outbox WHERE report_id IS NOT NULL AND rejected_status IS NULL)
		FROM telemetry_delivery WHERE singleton=1`).Row().Scan(&counts.Delivered, &counts.Pending)
	if err != nil {
		return nil
	}
	return &counts
}

func (d *Database) NextIncident(ctx context.Context) (Incident, error) {
	var first Incident
	err := d.read.WithContext(ctx).Raw(`SELECT j.id, j.time, j.backend_run_id, d.start_id, d.start_time
		FROM telemetry_outbox q CROSS JOIN journal_entries j CROSS JOIN telemetry_delivery d
		WHERE q.report_id IS NULL AND j.id=q.error_id
		ORDER BY q.error_id LIMIT 1`).Scan(&first).Error
	return first, err
}

// Replace only the pending jobs actually represented in this snapshot. An
// opt-out or journal reset removes the anchor, so a stale builder cannot insert.
func (d *Database) QueueDelivery(ctx context.Context, firstID int64, packet Delivery, covered []int64) error {
	return d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var used int64
		if err := tx.Raw("SELECT coalesce(sum(length(payload)),0) FROM telemetry_outbox WHERE report_id IS NOT NULL").Scan(&used).Error; err != nil {
			return err
		}
		if used+int64(len(packet.Payload)) > outboxLimit {
			return ErrOutboxFull
		}
		result := tx.Exec(`UPDATE telemetry_outbox SET report_id=?, payload=? WHERE error_id=? AND report_id IS NULL`, packet.ReportID, packet.Payload, firstID)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return storageError()
		}
		for len(covered) > 0 {
			n := min(500, len(covered))
			if err := tx.Exec("DELETE FROM telemetry_outbox WHERE report_id IS NULL AND error_id IN ?", covered[:n]).Error; err != nil {
				return err
			}
			covered = covered[n:]
		}
		return nil
	})
}

func (d *Database) NextDelivery(ctx context.Context) (Delivery, error) {
	var packet Delivery
	err := d.read.WithContext(ctx).Raw(`SELECT report_id, payload FROM telemetry_outbox
		WHERE report_id IS NOT NULL AND rejected_status IS NULL
		AND (SELECT enabled FROM telemetry_delivery WHERE singleton=1)
		ORDER BY error_id LIMIT 1`).Scan(&packet).Error
	return packet, err
}

func (d *Database) ConfirmDelivery(ctx context.Context, id string) error {
	return d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		result := tx.Exec("DELETE FROM telemetry_outbox WHERE report_id=? AND rejected_status IS NULL", id)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return storageError()
		}
		return tx.Exec("UPDATE telemetry_delivery SET delivered=delivered+1").Error
	})
}

func (d *Database) RejectDelivery(ctx context.Context, id string, status int) error {
	return d.db.WithContext(ctx).Exec("UPDATE telemetry_outbox SET rejected_status=? WHERE report_id=?", status, id).Error
}

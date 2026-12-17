package database

import (
	"bytes"
	"context"
	"encoding/json"
	"reflect"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"gorm.io/gorm/schema"
	"tungo-app/vpn-backend/models"
)

// The GORM JSON serializer handles reads. Its value adapter keeps the existing
// SQLite BLOB representation rather than changing stored JSON into TEXT.
type jsonBlobSerializer struct{ schema.JSONSerializer }

func (jsonBlobSerializer) Value(_ context.Context, _ *schema.Field, _ reflect.Value, value any) (any, error) {
	raw, err := json.Marshal(value)
	if bytes.Equal(raw, []byte("null")) {
		return nil, err
	}
	return raw, err
}

func init() { schema.RegisterSerializer("json_blob", jsonBlobSerializer{}) }

func (d *Database) SaveSession(record models.VPNSessionRecord) error {
	ctx, cancel := operation()
	defer cancel()
	err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		if err := tx.Table("vpn_sessions").Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "id"}},
			DoUpdates: clause.AssignmentColumns([]string{"ended_at", "state", "stats", "error"}),
		}).Create(&record).Error; err != nil {
			return err
		}
		recent := tx.Table("vpn_sessions").Select("id").
			Where("ended_at <> ?", "").Order("started_at DESC").Order("id DESC").Limit(1000)
		return tx.Table("vpn_sessions").Where("ended_at <> ?", "").
			Where("id NOT IN (?)", recent).Delete(&models.VPNSessionRecord{}).Error
	})
	if err != nil {
		return storageError()
	}
	return nil
}

func (d *Database) Sessions(limit int) ([]models.VPNSessionRecord, error) {
	if limit < 1 || limit > 100 {
		return nil, models.NewError("history_query", "invalid session history limit")
	}
	ctx, cancel := operation()
	defer cancel()
	result := []models.VPNSessionRecord{}
	if err := d.db.WithContext(ctx).Table("vpn_sessions").
		Order("started_at DESC").Order("id DESC").Limit(limit).Find(&result).Error; err != nil {
		return nil, storageError()
	}
	return result, nil
}

package database

import (
	"encoding/json"
	"errors"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"tungo-app/vpn-backend/models"
)

type settingsRow struct {
	Singleton int `gorm:"primaryKey;autoIncrement:false"`
	Settings  []byte
}

// Routing overlays persisted fields on the defaults supplied by the service.
func (d *Database) Routing(defaults models.AppRoutingSettings) (models.AppRoutingSettings, bool, error) {
	ctx, cancel := operation()
	defer cancel()
	var row settingsRow
	err := d.read.WithContext(ctx).Table("app_routing").Where("singleton = ?", 1).Take(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return defaults, false, nil
	}
	if err != nil {
		return models.AppRoutingSettings{}, false, storageError()
	}
	settings := defaults
	if json.Unmarshal(row.Settings, &settings) != nil {
		return settings, true, storageError()
	}
	return settings, true, nil
}

func (d *Database) SaveRouting(settings models.AppRoutingSettings) error {
	ctx, cancel := operation()
	defer cancel()
	raw, err := json.Marshal(settings)
	if err != nil {
		return storageError()
	}
	row := settingsRow{Singleton: 1, Settings: raw}
	if err := d.db.WithContext(ctx).Table("app_routing").Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "singleton"}}, DoUpdates: clause.AssignmentColumns([]string{"settings"}),
	}).Create(&row).Error; err != nil {
		return storageError()
	}
	return nil
}

// Settings overlays persisted fields on the defaults supplied by the service.
func (d *Database) Settings(defaults models.AppSettings) (models.AppSettings, bool, error) {
	ctx, cancel := operation()
	defer cancel()
	var row settingsRow
	err := d.read.WithContext(ctx).Table("app_settings").Where("singleton = ?", 1).Take(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return defaults, false, nil
	}
	if err != nil {
		return models.AppSettings{}, false, storageError()
	}
	settings := defaults
	if json.Unmarshal(row.Settings, &settings) != nil {
		return settings, true, storageError()
	}
	return settings, true, nil
}

// MigrateRouting never replaces settings already saved in the new format.
func (d *Database) MigrateRouting(settings models.AppRoutingSettings) error {
	ctx, cancel := operation()
	defer cancel()
	raw, err := json.Marshal(settings)
	if err != nil {
		return storageError()
	}
	err = d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		row := settingsRow{Singleton: 1, Settings: raw}
		if err := tx.Table("app_routing").Clauses(clause.OnConflict{
			Columns: []clause.Column{{Name: "singleton"}}, DoNothing: true,
		}).Create(&row).Error; err != nil {
			return err
		}
		return tx.Clauses(clause.OnConflict{
			Columns: []clause.Column{{Name: "name"}}, DoNothing: true,
		}).Create(&migrationFlag{Name: "routing_json"}).Error
	})
	if err != nil {
		return storageError()
	}
	return nil
}

// SaveSettings checks and increments the persisted revision in one transaction.
// The settings service validates application-specific values before saving.
func (d *Database) SaveSettings(settings models.AppSettings) (models.AppSettings, error) {
	if settings.Revision >= 1<<53-1 {
		return settings, models.NewError("settings_invalid", "invalid app settings")
	}
	ctx, cancel := operation()
	defer cancel()
	var current models.AppSettings
	err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var row settingsRow
		err := tx.Table("app_settings").Where("singleton = ?", 1).Take(&row).Error
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			return err
		}
		if err == nil && json.Unmarshal(row.Settings, &current) != nil {
			return storageError()
		}
		if current.Revision != settings.Revision {
			return models.NewError("settings_conflict", "app settings revision does not match")
		}
		if settings.ErrorTelemetryEnabled == nil {
			settings.ErrorTelemetryEnabled = current.ErrorTelemetryEnabled
		} else if current.TelemetryEnabled() != settings.TelemetryEnabled() {
			if err := setDelivery(tx, *settings.ErrorTelemetryEnabled); err != nil {
				return err
			}
		}
		settings.Revision++
		raw, err := json.Marshal(settings)
		if err != nil {
			return err
		}
		row = settingsRow{Singleton: 1, Settings: raw}
		return tx.Table("app_settings").Clauses(clause.OnConflict{
			Columns: []clause.Column{{Name: "singleton"}}, DoUpdates: clause.AssignmentColumns([]string{"settings"}),
		}).Create(&row).Error
	})
	if err != nil {
		var safe *models.AppError
		if errors.As(err, &safe) {
			return current, safe
		}
		return current, storageError()
	}
	return settings, nil
}

package database

import (
	"bytes"
	"encoding/json"
	"errors"

	"gorm.io/gorm"
	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

// profileRow adds encoded storage fields to the canonical public summary.
type profileRow struct {
	models.VPNProfileSummary `gorm:"embedded"`
	Configuration            []byte
	Identity                 []byte
	Position                 int
}

func (profileRow) TableName() string { return "profiles" }

type migrationFlag struct {
	Name string `gorm:"primaryKey"`
}

func (d *Database) Profiles() ([]models.VPNProfile, error) {
	ctx, cancel := operation()
	defer cancel()
	var rows []profileRow
	if err := d.db.WithContext(ctx).Order("position ASC").Order("id ASC").Find(&rows).Error; err != nil {
		return nil, storageError()
	}
	result := make([]models.VPNProfile, 0, len(rows))
	for _, row := range rows {
		config, err := vpn.Decode(row.Configuration)
		if err != nil {
			return nil, models.NewError("storage_corrupt", "В базе данных повреждён VPN-профиль.")
		}
		result = append(result, models.VPNProfile{Summary: row.VPNProfileSummary, Configuration: config})
	}
	return result, nil
}

func encodeProfile(profile models.VPNProfile) (profileRow, error) {
	raw, err := json.Marshal(profile.Configuration)
	return profileRow{
		VPNProfileSummary: profile.Summary,
		Configuration:     raw,
		Identity:          profileIdentity(profile),
	}, err
}

func profileIdentity(p models.VPNProfile) []byte {
	return bytes.Join([][]byte{p.Configuration.ClientPublicKey, p.Configuration.X25519PublicKey}, nil)
}

func (d *Database) InsertProfile(p models.VPNProfile) error {
	ctx, cancel := operation()
	defer cancel()
	row, err := encodeProfile(p)
	if err != nil {
		return storageError()
	}
	err = d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var duplicate int64
		if err := tx.Model(&profileRow{}).Where("identity = ?", row.Identity).Count(&duplicate).Error; err != nil {
			return err
		}
		if duplicate != 0 {
			return models.NewError("duplicate", "Этот профиль уже добавлен.")
		}
		if err := tx.Model(&profileRow{}).Select("COALESCE(MAX(position), 0) + 1").Scan(&row.Position).Error; err != nil {
			return err
		}
		return tx.Create(&row).Error
	})
	if err != nil {
		var safe *models.AppError
		if errors.As(err, &safe) {
			return safe
		}
		return storageError()
	}
	return nil
}

func (d *Database) DeleteProfile(id string) error {
	ctx, cancel := operation()
	defer cancel()
	result := d.db.WithContext(ctx).Where("id = ?", id).Delete(&profileRow{})
	if result.Error != nil {
		return storageError()
	}
	if result.RowsAffected == 0 {
		return models.NewError("profile_missing", "Профиль не найден.")
	}
	return nil
}

func (d *Database) UpdateProfile(p models.VPNProfile) error {
	ctx, cancel := operation()
	defer cancel()
	row, err := encodeProfile(p)
	if err != nil {
		return storageError()
	}
	err = d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var duplicate int64
		if err := tx.Model(&profileRow{}).Where("identity = ? AND id <> ?", row.Identity, row.ID).Count(&duplicate).Error; err != nil {
			return err
		}
		if duplicate != 0 {
			return models.NewError("duplicate", "Этот профиль уже добавлен.")
		}
		result := tx.Model(&profileRow{}).Where("id = ?", row.ID).
			Select("Name", "Endpoint", "Transport", "Configuration", "Identity").Updates(row)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected == 0 {
			return models.NewError("profile_missing", "Профиль не найден.")
		}
		return nil
	})
	if err != nil {
		var safe *models.AppError
		if errors.As(err, &safe) {
			return safe
		}
		return storageError()
	}
	return nil
}

func (d *Database) MigrationDone(name string) (bool, error) {
	ctx, cancel := operation()
	defer cancel()
	var count int64
	if err := d.db.WithContext(ctx).Model(&migrationFlag{}).Where("name = ?", name).Count(&count).Error; err != nil {
		return false, storageError()
	}
	return count != 0, nil
}

// MigrateProfiles commits the validated JSON profiles and migration marker
// together. It never removes or changes the migration input.
func (d *Database) MigrateProfiles(profiles []models.VPNProfile) error {
	ctx, cancel := operation()
	defer cancel()
	err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		for i, profile := range profiles {
			row, err := encodeProfile(profile)
			if err != nil {
				return err
			}
			row.Position = i
			if err := tx.Create(&row).Error; err != nil {
				return err
			}
		}
		return tx.Create(&migrationFlag{Name: "profiles_json"}).Error
	})
	if err != nil {
		return storageError()
	}
	return nil
}

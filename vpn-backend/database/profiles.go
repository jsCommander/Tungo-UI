package database

import (
	"errors"

	"gorm.io/gorm"
	"tungo-app/vpn-backend/models"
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

func encodeProfile(profile models.VPNProfile) profileRow {
	return profileRow{
		VPNProfileSummary: profile.Summary,
		Configuration:     profile.Configuration,
		Identity:          profile.Identity,
	}
}

func (d *Database) InsertProfile(p models.VPNProfile) error {
	row := encodeProfile(p)
	return d.profileTransaction(func(tx *gorm.DB) error {
		var duplicate int64
		if err := tx.Model(&profileRow{}).Where("identity = ?", row.Identity).Count(&duplicate).Error; err != nil {
			return err
		}
		if duplicate != 0 {
			return models.NewError("duplicate", "profile already exists")
		}
		if err := tx.Model(&profileRow{}).Select("COALESCE(MAX(position), 0) + 1").Scan(&row.Position).Error; err != nil {
			return err
		}
		return tx.Create(&row).Error
	})
}

func (d *Database) ProfileSummaries() ([]models.VPNProfileSummary, error) {
	ctx, cancel := operation()
	defer cancel()
	var rows []struct {
		models.VPNProfileSummary `gorm:"embedded"`
		Broken                   bool
	}
	if err := d.read.WithContext(ctx).Raw(`SELECT id, name, endpoint, transport,
		identity = CAST('invalid:' || id AS BLOB) AS broken FROM profiles ORDER BY position, id`).Scan(&rows).Error; err != nil {
		return nil, storageError()
	}
	result := make([]models.VPNProfileSummary, len(rows))
	for i, row := range rows {
		result[i] = row.VPNProfileSummary
		result[i].Invalid = row.Broken
	}
	return result, nil
}

func loadProfile(tx *gorm.DB, id string) (models.VPNProfile, error) {
	var row profileRow
	err := tx.Where("id = ?", id).Take(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return models.VPNProfile{}, models.NewError("profile_missing", "profile not found")
	}
	if err != nil {
		return models.VPNProfile{}, storageError()
	}
	row.Invalid = string(row.Identity) == "invalid:"+id
	return models.VPNProfile{Summary: row.VPNProfileSummary, Configuration: row.Configuration, Identity: row.Identity}, nil
}

func (d *Database) Profile(id string) (models.VPNProfile, error) {
	ctx, cancel := operation()
	defer cancel()
	return loadProfile(d.read.WithContext(ctx), id)
}

func (d *Database) profileTransaction(fn func(*gorm.DB) error) error {
	ctx, cancel := operation()
	defer cancel()
	err := d.db.WithContext(ctx).Transaction(fn)
	var safe *models.AppError
	if err != nil && !errors.As(err, &safe) {
		return storageError()
	}
	return err
}

// BeginSession validates the exact configuration reserved by this session.
func (d *Database) BeginSession(record *models.VPNSessionRecord, validate func([]byte) error) error {
	return d.profileTransaction(func(tx *gorm.DB) error {
		p, err := loadProfile(tx, record.ProfileID)
		if err != nil {
			return err
		}
		if err := validate(p.Configuration); err != nil {
			return err
		}
		record.ProfileName = p.Summary.Name
		return tx.Table("vpn_sessions").Create(record).Error
	})
}

func editableProfile(tx *gorm.DB, id string) error {
	var active int64
	if err := tx.Table("vpn_sessions").Where("profile_id = ? AND ended_at = ''", id).Count(&active).Error; err != nil {
		return err
	}
	if active != 0 {
		return models.NewError("busy", "cannot change an active profile")
	}
	return nil
}

func (d *Database) DeleteProfile(id string) (string, error) {
	var name string
	err := d.profileTransaction(func(tx *gorm.DB) error {
		if err := editableProfile(tx, id); err != nil {
			return err
		}
		result := tx.Model(&profileRow{}).Where("id = ?", id).Select("name").Scan(&name)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected == 0 {
			return models.NewError("profile_missing", "profile not found")
		}
		return tx.Where("id = ?", id).Delete(&profileRow{}).Error
	})
	return name, err
}

func (d *Database) UpdateProfile(id string, change func(*models.VPNProfile) error) error {
	return d.profileTransaction(func(tx *gorm.DB) error {
		if err := editableProfile(tx, id); err != nil {
			return err
		}
		p, err := loadProfile(tx, id)
		if err != nil {
			return err
		}
		if err := change(&p); err != nil {
			return err
		}
		row := encodeProfile(p)
		var duplicate int64
		if err := tx.Model(&profileRow{}).Where("identity = ? AND id <> ?", row.Identity, row.ID).Count(&duplicate).Error; err != nil {
			return err
		}
		if duplicate != 0 {
			return models.NewError("duplicate", "profile already exists")
		}
		return tx.Model(&profileRow{}).Where("id = ?", id).
			Select("Name", "Endpoint", "Transport", "Configuration", "Identity").Updates(row).Error
	})
}

func (d *Database) MigrationDone(name string) (bool, error) {
	ctx, cancel := operation()
	defer cancel()
	var count int64
	if err := d.read.WithContext(ctx).Model(&migrationFlag{}).Where("name = ?", name).Count(&count).Error; err != nil {
		return false, storageError()
	}
	return count != 0, nil
}

// MigrateProfiles commits the original profiles and migration marker
// together. It never removes or changes the migration input.
func (d *Database) MigrateProfiles(profiles []models.VPNProfile) error {
	ctx, cancel := operation()
	defer cancel()
	err := d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		for i, profile := range profiles {
			row := encodeProfile(profile)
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

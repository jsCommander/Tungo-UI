package models

type AppSettings struct {
	Revision          uint64  `json:"revision"`
	ThemeMode         string  `json:"theme_mode"`
	SelectedProfileID string  `json:"selected_profile_id"`
	UIScale           float64 `json:"ui_scale"`
	SFXMuted          bool    `json:"sfx_muted"`
}

package models

// VPNSessionRecord is history, never evidence of a currently connected tunnel.
type VPNSessionRecord struct {
	ID          string             `json:"id"`
	ProfileID   string             `json:"profile_id"`
	ProfileName string             `json:"profile_name"`
	StartedAt   string             `json:"started_at"`
	EndedAt     string             `json:"ended_at"`
	State       VPNConnectionState `json:"state"`
	Stats       VPNConnectionStats `json:"stats" gorm:"serializer:json_blob"`
	Error       *AppError          `json:"error,omitempty" gorm:"serializer:json_blob"`
}

type VPNSessionView struct {
	VPNSessionRecord
	Error *ErrorCode `json:"error,omitempty"`
}

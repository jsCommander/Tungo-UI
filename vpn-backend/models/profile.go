// Package models describes application data, independently of storage and UI.
package models

// VPNProfileSummary is safe to send to the interface.
type VPNProfileSummary struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Endpoint  string `json:"endpoint"`
	Transport string `json:"transport"`
	Invalid   bool   `json:"invalid" gorm:"-"`
}

// VPNProfile contains secrets. Only Summary may cross the UI state boundary.
type VPNProfile struct {
	Summary       VPNProfileSummary `json:"-"`
	Configuration []byte            `json:"-"`
	Identity      []byte            `json:"-"`
}

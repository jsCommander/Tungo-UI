// Package models describes application data, independently of storage and UI.
package models

import "tungo/vpn"

// VPNProfileSummary is safe to send to the interface.
type VPNProfileSummary struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Endpoint  string `json:"endpoint"`
	Transport string `json:"transport"`
}

// VPNProfile contains secrets. Only Summary may cross the UI state boundary.
type VPNProfile struct {
	Summary       VPNProfileSummary `json:"-"`
	Configuration vpn.Configuration `json:"-"`
}

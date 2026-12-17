package routing

import (
	_ "embed"
	"encoding/json"
	"slices"

	"tungo-app/vpn-backend/models"
)

//go:embed routing_preset.json
var presetJSON []byte

// ExcludedPackages returns the built-in Android bypass preset when enabled.
func ExcludedPackages(settings models.AppRoutingSettings) []string {
	if !settings.RUPreset {
		return []string{}
	}
	var apps []struct {
		PackageID string `json:"package_id"`
	}
	if err := json.Unmarshal(presetJSON, &apps); err != nil {
		panic("invalid embedded Android routing preset")
	}
	packages := make([]string, 0, len(apps))
	for _, app := range apps {
		packages = append(packages, app.PackageID)
	}
	slices.Sort(packages)
	return slices.Compact(packages)
}

package routing

import (
	"slices"

	"tungo-app/vpn-backend/models"
)

func Clone(r models.AppRoutingSettings) models.AppRoutingSettings {
	r.BypassPackages = append([]string{}, r.BypassPackages...)
	r.VPNPackages = append([]string{}, r.VPNPackages...)
	return r
}

// ExcludedPackages applies personal overrides to the selected preset.
func ExcludedPackages(r models.AppRoutingSettings, preset []models.RoutingApp) []string {
	packages := slices.Clone(r.BypassPackages)
	if r.RUPreset {
		for _, app := range preset {
			packages = append(packages, app.PackageID)
		}
	}
	packages = slices.DeleteFunc(packages, func(id string) bool { return slices.Contains(r.VPNPackages, id) })
	slices.Sort(packages)
	return slices.Compact(packages)
}

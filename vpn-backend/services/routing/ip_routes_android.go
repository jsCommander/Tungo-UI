package routing

import (
	_ "embed"
	"slices"
)

//go:embed ip_routes_android.json
var ipRoutePresetJSON []byte

// ExcludedIPRoutes returns the size-limited bypass list for Android 13+.
func ExcludedIPRoutes() ([]string, []string) {
	return slices.Clone(ipRoutePreset.ExcludedRoutesV4), slices.Clone(ipRoutePreset.ExcludedRoutesV6)
}

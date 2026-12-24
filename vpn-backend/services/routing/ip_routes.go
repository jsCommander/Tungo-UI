package routing

import (
	"encoding/json"
	"runtime"
	"slices"

	"tungo/vpn"
)

type ipRoutes struct {
	TunnelRoutesV4   []string
	TunnelRoutesV6   []string
	ExcludedRoutesV4 []string
	ExcludedRoutesV6 []string
}

var ipRoutePreset = func() ipRoutes {
	var routes ipRoutes
	if err := json.Unmarshal(ipRoutePresetJSON, &routes); err != nil ||
		len(routes.TunnelRoutesV4) == 0 || len(routes.TunnelRoutesV6) == 0 ||
		(runtime.GOOS == "android" && (len(routes.ExcludedRoutesV4) == 0 || len(routes.ExcludedRoutesV6) == 0)) {
		panic("invalid embedded IP routing preset")
	}
	return routes
}()

// ApplyIPRoutePreset replaces the profile's routes in the session copy.
func ApplyIPRoutePreset(config *vpn.Configuration) {
	config.TunnelRoutesV4 = slices.Clone(ipRoutePreset.TunnelRoutesV4)
	config.TunnelRoutesV6 = slices.Clone(ipRoutePreset.TunnelRoutesV6)
}

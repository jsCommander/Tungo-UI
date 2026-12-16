package routing

import (
	_ "embed"
	"encoding/json"
	"slices"

	"tungo/vpn"
)

//go:embed ip_routes.json
var ipRoutePresetJSON []byte

type ipRoutes struct {
	TunnelRoutesV4 []string
	TunnelRoutesV6 []string
}

var ipRoutePreset = func() ipRoutes {
	var routes ipRoutes
	if err := json.Unmarshal(ipRoutePresetJSON, &routes); err != nil || len(routes.TunnelRoutesV4) == 0 || len(routes.TunnelRoutesV6) == 0 {
		panic("invalid embedded IP routing preset")
	}
	return routes
}()

// ApplyIPRoutePreset replaces the profile's routes in the session copy.
func ApplyIPRoutePreset(config *vpn.Configuration) {
	config.TunnelRoutesV4 = slices.Clone(ipRoutePreset.TunnelRoutesV4)
	config.TunnelRoutesV6 = slices.Clone(ipRoutePreset.TunnelRoutesV6)
}

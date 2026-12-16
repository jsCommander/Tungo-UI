package models

type RoutingApp struct {
	Name      string `json:"name"`
	PackageID string `json:"package_id"`
	Category  string `json:"category"`
}

type AppRoutingSettings struct {
	Revision       uint64   `json:"revision"`
	RUPreset       bool     `json:"ru_preset"`
	IPRoutePreset  bool     `json:"ip_route_preset"`
	BypassPackages []string `json:"bypass_packages"`
	VPNPackages    []string `json:"vpn_packages"`
}

type AppRoutingView struct {
	Supported       bool               `json:"supported"`
	Settings        AppRoutingSettings `json:"settings"`
	Preset          []RoutingApp       `json:"preset"`
	AppliedRevision uint64             `json:"applied_revision"`
	Pending         bool               `json:"pending"`
	Error           string             `json:"error"`
}

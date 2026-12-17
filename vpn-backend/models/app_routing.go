package models

type AppRoutingSettings struct {
	Revision      uint64 `json:"revision"`
	RUPreset      bool   `json:"ru_preset"`
	IPRoutePreset bool   `json:"ip_route_preset"`
}

type AppRoutingView struct {
	Supported       bool               `json:"supported"`
	Settings        AppRoutingSettings `json:"settings"`
	AppliedRevision uint64             `json:"applied_revision"`
	Pending         bool               `json:"pending"`
	Error           *ErrorCode         `json:"error"`
}

package models

type TunnelServiceStatus string

const (
	TunnelServiceNotRequired TunnelServiceStatus = "not_required"
	TunnelServiceNeedsSetup  TunnelServiceStatus = "needs_setup"
	TunnelServiceNeedsUpdate TunnelServiceStatus = "needs_update"
	TunnelServiceReady       TunnelServiceStatus = "ready"
)

type TunnelServiceView struct {
	Status TunnelServiceStatus `json:"status"`
}

// Package routing implements tunnel routing choices.
package routing

import "tungo-app/vpn-backend/models"

func Default() models.AppRoutingSettings {
	return models.AppRoutingSettings{Revision: 1, RUPreset: true, IPRoutePreset: true}
}

func Validate(settings models.AppRoutingSettings) error {
	if settings.Revision == 0 || settings.Revision > 1<<63-1 {
		return models.NewError("routing_invalid", "invalid routing revision")
	}
	return nil
}

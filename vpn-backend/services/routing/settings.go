// Package routing implements tunnel routing choices.
package routing

import (
	_ "embed"
	"encoding/json"
	"regexp"
	"slices"

	"tungo-app/vpn-backend/models"
)

//go:embed routing_preset.json
var presetJSON []byte

func Default() models.AppRoutingSettings {
	return models.AppRoutingSettings{Revision: 1, RUPreset: true, IPRoutePreset: true, BypassPackages: []string{}, VPNPackages: []string{}}
}

func Preset() []models.RoutingApp {
	var apps []models.RoutingApp
	if err := json.Unmarshal(presetJSON, &apps); err != nil {
		panic("invalid embedded Android routing preset")
	}
	return apps
}

var packageID = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$`)

func Normalize(r models.AppRoutingSettings) (models.AppRoutingSettings, error) {
	if r.Revision == 0 || r.Revision > 1<<63-1 || len(r.BypassPackages)+len(r.VPNPackages) > 512 {
		return r, models.NewError("routing_invalid", "Недопустимые настройки маршрутизации (не более 512 личных правил).")
	}
	r = Clone(r)
	for _, list := range [][]string{r.BypassPackages, r.VPNPackages} {
		for _, id := range list {
			if len(id) > 255 || !packageID.MatchString(id) {
				return r, models.NewError("routing_invalid", "Выберите приложение с корректным идентификатором пакета. Маски не поддерживаются.")
			}
		}
		slices.Sort(list)
	}
	r.BypassPackages, r.VPNPackages = slices.Compact(r.BypassPackages), slices.Compact(r.VPNPackages)
	for _, id := range r.BypassPackages {
		if slices.Contains(r.VPNPackages, id) {
			return r, models.NewError("routing_invalid", "Для одного приложения нельзя задать два разных маршрута.")
		}
	}
	return r, nil
}

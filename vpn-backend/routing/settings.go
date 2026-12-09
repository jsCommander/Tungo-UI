// Package routing owns Android application-routing choices and their storage.
package routing

import (
	_ "embed"
	"encoding/json"
	"regexp"
	"slices"

	"tungo-app/vpn-backend/failure"
)

//go:embed routing_preset.json
var presetJSON []byte

type App struct {
	Name      string `json:"name"`
	PackageID string `json:"package_id"`
	Category  string `json:"category"`
}

type Settings struct {
	Revision       uint64   `json:"revision"`
	RUPreset       bool     `json:"ru_preset"`
	BypassPackages []string `json:"bypass_packages"`
	VPNPackages    []string `json:"vpn_packages"`
}

type View struct {
	Supported       bool     `json:"supported"`
	Settings        Settings `json:"settings"`
	Preset          []App    `json:"preset"`
	AppliedRevision uint64   `json:"applied_revision"`
	Pending         bool     `json:"pending"`
	Error           string   `json:"error"`
}

func Default() Settings {
	return Settings{Revision: 1, RUPreset: true, BypassPackages: []string{}, VPNPackages: []string{}}
}

func Preset() []App {
	var apps []App
	if err := json.Unmarshal(presetJSON, &apps); err != nil {
		panic("invalid embedded Android routing preset")
	}
	return apps
}

func (r Settings) Clone() Settings {
	r.BypassPackages = append([]string{}, r.BypassPackages...)
	r.VPNPackages = append([]string{}, r.VPNPackages...)
	return r
}

func (r Settings) ExcludedPackages() []string {
	packages := slices.Clone(r.BypassPackages)
	if r.RUPreset {
		for _, app := range Preset() {
			packages = append(packages, app.PackageID)
		}
	}
	packages = slices.DeleteFunc(packages, func(id string) bool { return slices.Contains(r.VPNPackages, id) })
	slices.Sort(packages)
	return slices.Compact(packages)
}

var packageID = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$`)

func Normalize(r Settings) (Settings, error) {
	if r.Revision == 0 || r.Revision > 1<<63-1 || len(r.BypassPackages)+len(r.VPNPackages) > 512 {
		return r, failure.New("routing_invalid", "Недопустимые настройки маршрутизации (не более 512 личных правил).")
	}
	r = r.Clone()
	for _, list := range [][]string{r.BypassPackages, r.VPNPackages} {
		for _, id := range list {
			if len(id) > 255 || !packageID.MatchString(id) {
				return r, failure.New("routing_invalid", "Выберите приложение с корректным идентификатором пакета. Маски не поддерживаются.")
			}
		}
		slices.Sort(list)
	}
	r.BypassPackages, r.VPNPackages = slices.Compact(r.BypassPackages), slices.Compact(r.VPNPackages)
	for _, id := range r.BypassPackages {
		if slices.Contains(r.VPNPackages, id) {
			return r, failure.New("routing_invalid", "Для одного приложения нельзя задать два разных маршрута.")
		}
	}
	return r, nil
}

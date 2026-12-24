//go:build !android

package routing

import _ "embed"

//go:embed ip_routes.json
var ipRoutePresetJSON []byte

//go:build !android

package telemetry

import (
	"os"
	"regexp"
)

func deviceInfo() (string, string) {
	data, _ := os.ReadFile("/etc/os-release")
	value := func(key string) string {
		m := regexp.MustCompile(`(?m)^` + key + `="?([A-Za-z0-9._-]{1,32})"?$`).FindSubmatch(data)
		if m != nil {
			return string(m[1])
		}
		return ""
	}
	return value("ID") + " " + value("VERSION_ID"), ""
}

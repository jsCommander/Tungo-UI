//go:build darwin

package main

import (
	"fmt"
	"os"
	"path/filepath"

	"tungo-app/platforms/macos"
)

func main() {
	o, err := parseOptions(os.Args[1:])
	if err == nil {
		var exe string
		exe, err = os.Executable()
		if err == nil {
			err = serve(o, macos.Runner{Executable: filepath.Join(filepath.Dir(exe), "tungo-tunnel")})
		}
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "source=service.backend · TunGo backend:", err)
		os.Exit(1)
	}
}

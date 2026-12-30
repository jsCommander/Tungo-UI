//go:build linux && !android

package main

import (
	"fmt"
	"os"

	"tungo-app/platforms/linux"
)

func main() {
	o, err := parseOptions(os.Args[1:])
	if err == nil {
		err = serve(o, linux.Runner{})
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "source=service.backend · TunGo backend:", err)
		os.Exit(1)
	}
}

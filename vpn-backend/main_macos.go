//go:build darwin

package main

import (
	"fmt"
	"os"

	"tungo-app/platforms/macos"
)

func main() {
	o, err := parseOptions(os.Args[1:])
	if err == nil {
		err = serve(o, macos.Runner{Executable: o.tunnel})
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "TunGo backend:", err)
		os.Exit(1)
	}
}

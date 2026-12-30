package main

import (
	"fmt"
	"os"

	"tungo-app/platforms/windows"
)

func main() {
	o, err := parseOptions(os.Args[1:])
	if err == nil {
		err = serve(o, windows.Runner{})
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "source=service.backend · TunGo backend:", err)
		os.Exit(1)
	}
}

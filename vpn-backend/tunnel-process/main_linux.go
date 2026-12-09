//go:build linux && !android

// The tunnel process accepts one configuration over an authenticated channel
// and owns network cleanup. It has no GUI API or profile store.
package main

import (
	"flag"
	"io"
	"os"

	"tungo-app/platforms/linux"
	"tungo-app/vpn-backend/services/journal"
)

func main() {
	journal.SilenceCoreLogs()
	flags := flag.NewFlagSet("tungo-tunnel", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	socket := flags.String("socket", "", "")
	uid := flags.Int("uid", 0, "")
	if flags.Parse(os.Args[1:]) != nil || flags.NArg() != 0 || linux.RunTunnelProcess(*socket, *uid) != nil {
		os.Exit(1)
	}
}

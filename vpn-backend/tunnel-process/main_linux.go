//go:build linux && !android

// The tunnel process accepts one configuration over an authenticated channel
// and owns network cleanup. It has no GUI API or profile store.
package main

import (
	"flag"
	"fmt"
	"io"
	"os"

	"tungo-app/platforms/linux"
	"tungo-app/vpn-backend/services/journal"
)

func main() {
	journal.SilenceCoreLogs()
	if len(os.Args) == 2 && os.Args[1] == "--check-service" {
		if linux.CheckService() != nil {
			os.Exit(1)
		}
		return
	}
	flags := flag.NewFlagSet("tungo-tunnel", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	uid := flags.Int("uid", 0, "")
	activated := flags.Bool("systemd-socket", false, "")
	if flags.Parse(os.Args[1:]) != nil || flags.NArg() != 0 || !*activated {
		os.Exit(1)
	}
	if err := linux.RunActivatedTunnel(*uid); err != nil {
		fmt.Fprintf(os.Stderr, "source=service.tun · Tunnel service exited with an error: %s\n", journal.ErrorMessage(err))
		os.Exit(1)
	}
}

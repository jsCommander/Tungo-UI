//go:build darwin

package main

import (
	"flag"
	"io"
	"os"

	"tungo-app/platforms/macos"
	"tungo-app/vpn-backend/services/journal"
)

func main() {
	journal.SilenceCoreLogs()
	flags := flag.NewFlagSet("tungo-tunnel", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	socket := flags.String("socket", "", "")
	uid := flags.Int("uid", 0, "")
	if flags.Parse(os.Args[1:]) != nil || flags.NArg() != 0 || macos.RunTunnelProcess(*socket, *uid) != nil {
		os.Exit(1)
	}
}

//go:build darwin

package main

import (
	"flag"
	"fmt"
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
	activated := flags.Bool("launchd-socket", false, "")
	install := flags.Bool("install-launchd-service", false, "")
	uid := flags.Int("uid", 0, "")
	if flags.Parse(os.Args[1:]) != nil || flags.NArg() != 0 {
		os.Exit(1)
	}
	var err error
	switch {
	case *install && !*activated && *socket == "":
		err = macos.InstallLaunchdService(*uid)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	case *activated && !*install && *socket == "":
		err = macos.RunLaunchdTunnel(*uid)
	case *socket != "" && !*install && !*activated:
		err = macos.RunTunnelProcess(*socket, *uid)
	default:
		os.Exit(1)
	}
	if err != nil {
		os.Exit(1)
	}
}

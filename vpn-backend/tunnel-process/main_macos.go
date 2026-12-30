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
	if len(os.Args) == 2 && os.Args[1] == "--check-service" {
		if macos.CheckService() != nil {
			os.Exit(1)
		}
		return
	}
	flags := flag.NewFlagSet("tungo-tunnel", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	activated := flags.Bool("launchd-socket", false, "")
	install := flags.Bool("install-launchd-service", false, "")
	uid := flags.Int("uid", 0, "")
	if flags.Parse(os.Args[1:]) != nil || flags.NArg() != 0 {
		os.Exit(1)
	}
	var err error
	switch {
	case *install && !*activated:
		err = macos.InstallLaunchdService(*uid)
		if err != nil {
			fmt.Fprintln(os.Stderr, "source=service.tun ·", err)
		}
	case *activated && !*install:
		err = macos.RunLaunchdTunnel(*uid)
	default:
		os.Exit(1)
	}
	if err != nil {
		os.Exit(1)
	}
}

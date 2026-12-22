//go:build darwin || (linux && !android) || windows

package main

import (
	"context"
	"flag"
	"fmt"
	"net"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo-app/vpn-backend/utils"
)

type options struct {
	runtimeRoot string
	data        string
	tunnel      string
	test        bool
	testRouting bool
}

func parseOptions(arguments []string) (options, error) {
	var o options
	flags := flag.NewFlagSet("tungo-backend", flag.ContinueOnError)
	flags.StringVar(&o.runtimeRoot, "runtime", "", "")
	flags.StringVar(&o.data, "data", "", "")
	flags.StringVar(&o.tunnel, "tunnel", "", "")
	flags.BoolVar(&o.test, "test-profile", false, "")
	flags.BoolVar(&o.testRouting, "test-app-routing", false, "")
	err := flags.Parse(arguments)
	return o, err
}

// Only the isolated UI fixture may exercise Android routing without a device.
// The control server still rejects real connect/apply_routing in test mode.
type routingFixture struct{ vpnconnection.TunnelRunner }

func (routingFixture) SupportsAppRouting() bool { return true }

func serve(o options, session vpnconnection.TunnelRunner) error {
	if o.runtimeRoot == "" || !filepath.IsAbs(o.runtimeRoot) {
		return fmt.Errorf("absolute runtime path required")
	}
	if o.test != (o.data != "") {
		return fmt.Errorf("test mode requires an isolated data directory")
	}
	if o.testRouting && !o.test {
		return fmt.Errorf("test app routing requires an isolated test profile")
	}
	if err := os.MkdirAll(o.runtimeRoot, 0700); err != nil {
		return err
	}
	info, err := os.Lstat(o.runtimeRoot)
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("invalid runtime directory")
	}
	if err = os.Chmod(o.runtimeRoot, 0700); err != nil {
		return err
	}
	unlock, err := utils.LockTungoInstance(o.runtimeRoot)
	if err != nil {
		return err
	}
	defer unlock()
	root := o.data
	if root == "" {
		base, e := os.UserConfigDir()
		if e != nil {
			return e
		}
		root = filepath.Join(base, "TunGo")
	}
	db, err := database.Open(root)
	if err != nil {
		return err
	}
	defer db.Close()
	journal.SilenceCoreLogs()
	if o.testRouting {
		session = routingFixture{session}
	}
	controller, err := httpapi.NewApplication(db, session, o.test)
	if err != nil {
		return err
	}
	defer controller.Close()
	s, err := httpapi.New(controller)
	if err != nil {
		return err
	}
	defer s.Close()
	s.ConfigureUpdates(o.runtimeRoot, !o.test)
	if setup, ok := session.(httpapi.TunnelServiceSetup); ok && !o.test {
		s.ConfigureTunnelService(setup)
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	defer l.Close()
	cleanup, err := utils.WriteTungoInstanceLockInfo(o.runtimeRoot, s.InstanceLockInfo(l))
	if err != nil {
		return err
	}
	defer cleanup()
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	return s.Serve(ctx, l)
}

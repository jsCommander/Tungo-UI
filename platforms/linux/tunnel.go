//go:build linux && !android

package linux

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/signal"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/vpnconnection"
	clientconfig "tungo/vpn"
)

type Runner struct{}

const serviceSocket = "/run/tungo-vpn/control.sock"

func peerUID(c *net.UnixConn) (uint32, error) {
	raw, err := c.SyscallConn()
	if err != nil {
		return 0, err
	}
	var uid uint32
	var credentialErr error
	err = raw.Control(func(fd uintptr) {
		u, e := unix.GetsockoptUcred(int(fd), unix.SOL_SOCKET, unix.SO_PEERCRED)
		credentialErr = e
		if e == nil {
			uid = u.Uid
		}
	})
	return uid, errors.Join(err, credentialErr)
}
func CheckService() error {
	if os.Geteuid() == 0 {
		return errors.New("service check requires a regular user")
	}
	conn, err := net.DialTimeout("unix", serviceSocket, 5*time.Second)
	if err != nil {
		return err
	}
	if uid, err := peerUID(conn.(*net.UnixConn)); err != nil || uid != 0 {
		conn.Close()
		return errors.New("invalid VPN service identity")
	}
	return vpnconnection.ProbeService(conn)
}

func (d Runner) Run(ctx context.Context, config clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	dialer := net.Dialer{Timeout: 5 * time.Second}
	conn, err := dialer.DialContext(ctx, "unix", serviceSocket)
	if err == nil {
		c := conn.(*net.UnixConn)
		defer c.Close()
		if uid, err := peerUID(c); err != nil || uid != 0 {
			return models.NewError("installation", "invalid VPN service identity")
		}
		if vpnconnection.BeginSession(c) != nil {
			return models.NewError("installation", "incompatible Linux VPN service")
		}
		return runConnection(ctx, c, config, update)
	}
	if ctx.Err() != nil {
		return nil
	}
	return models.NewError("installation", "installed Linux VPN service unavailable")
}

func runConnection(ctx context.Context, c *net.UnixConn, config clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	if ctx.Err() != nil {
		return nil
	}
	_ = c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if json.NewEncoder(c).Encode(config) != nil {
		return models.NewError("ipc", "could not send configuration to tunnel helper")
	}
	_ = c.SetWriteDeadline(time.Time{})
	finished := make(chan struct{})
	defer close(finished)
	go func() {
		select {
		case <-ctx.Done():
			_ = c.SetWriteDeadline(time.Now().Add(time.Second))
			_ = json.NewEncoder(c).Encode("stop")
		case <-finished:
		}
	}()
	dec := json.NewDecoder(c)
	for {
		var e vpnconnection.TunnelEvent
		if err := dec.Decode(&e); err != nil {
			return vpnconnection.LostHelper(err)
		}
		if e.Snapshot != nil {
			update(*e.Snapshot)
		}
		if e.Log != nil {
			journal.ForwardSessionLog(ctx, *e.Log)
		}
		if e.Done {
			if e.Error != nil {
				return e.Error
			}
			return nil
		}
	}
}

// RunActivatedTunnel serves an accepted socket handed to the tunnel by systemd.
// The UID is set in the unit by the administrator who installed TunGo.
func RunActivatedTunnel(uid int) error {
	if os.Geteuid() != 0 || uid <= 0 {
		return errors.New("tunnel service requires root and an unprivileged owner")
	}
	conn, err := net.FileConn(os.Stdin)
	if err != nil {
		return err
	}
	defer conn.Close()
	c, ok := conn.(*net.UnixConn)
	if !ok {
		return errors.New("tunnel service requires a Unix connection")
	}
	return serveConnection(c, uint32(uid))
}

func serveConnection(c *net.UnixConn, uid uint32) error {
	owner, err := peerUID(c)
	if err != nil || owner != uid {
		return errors.New("invalid tunnel process owner")
	}
	send := vpnconnection.NewTunnelSender(c)
	finish := func(err *models.AppError) error {
		return send(vpnconnection.TunnelEvent{Done: true, Error: err})
	}
	dec := json.NewDecoder(io.LimitReader(c, profiles.MaxSessionBytes+4096))
	_ = c.SetDeadline(time.Now().Add(8 * time.Second))
	raw, err := vpnconnection.ReadSession(c, dec)
	if err != nil || raw == nil {
		return err
	}
	_ = c.SetDeadline(time.Time{})
	lock, err := os.OpenFile("/run/tungo-gui.lock", os.O_CREATE|os.O_RDWR|unix.O_NOFOLLOW, 0600)
	if err != nil {
		return finish(models.NewError("lock", "could not acquire tunnel helper lock"))
	}
	defer lock.Close()
	if unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB) != nil {
		return finish(models.NewError("helper_busy", "another tunnel process is running"))
	}
	config, err := profiles.DecodeSession(raw)
	if err != nil {
		var safe *models.AppError
		if !errors.As(err, &safe) {
			safe = models.NewError("configuration", "VPN configuration validation failed")
		}
		return finish(safe)
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	defer cancel()
	go func() {
		var stop string
		if err := dec.Decode(&stop); err != nil && ctx.Err() == nil {
			fmt.Fprintf(os.Stderr, "source=ipc.tunnel · Tunnel control read failed: reason=%s\n", journal.ErrorMessage(err))
		}
		cancel()
	}()
	sessionCtx := journal.WithSessionLogs(ctx, func(entry models.JournalEntry) {
		if send(vpnconnection.TunnelEvent{Log: &entry}) != nil {
			cancel()
		}
	})
	err = vpnconnection.RunTunnel(sessionCtx, config, func(s models.VPNConnectionSnapshot) {
		if send(vpnconnection.TunnelEvent{Snapshot: &s}) != nil {
			cancel()
		}
	}, clientconfig.Options{})
	cancel()
	var safe *models.AppError
	if err != nil && !errors.As(err, &safe) {
		safe = models.NewError("helper_failure", "VPN tunnel helper failed")
	}
	return finish(safe)
}

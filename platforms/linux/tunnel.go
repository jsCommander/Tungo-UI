//go:build linux && !android

package linux

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/vpnconnection"
	clientconfig "tungo/vpn"
)

type Runner struct{ Executable string }

const (
	serviceSocket = "/run/tungo-vpn/control.sock"
	serviceUnit   = "/opt/TunGo/installer/tungo-vpn.socket"
)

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
func (d Runner) Run(ctx context.Context, config clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	dialer := net.Dialer{Timeout: 5 * time.Second}
	conn, err := dialer.DialContext(ctx, "unix", serviceSocket)
	if err == nil {
		c := conn.(*net.UnixConn)
		defer c.Close()
		if uid, err := peerUID(c); err != nil || uid != 0 {
			return models.NewError("authorization", "invalid VPN service identity")
		}
		return runConnection(ctx, c, config, update)
	}
	if ctx.Err() != nil {
		return nil
	}
	// Older installations and systems without systemd still have the polkit helper.
	if !errors.Is(err, os.ErrNotExist) {
		return models.NewError("authorization", "could not access the installed VPN service")
	}
	if _, err := os.Lstat(serviceUnit); !errors.Is(err, os.ErrNotExist) {
		return models.NewError("installation", "the installed VPN service socket is unavailable")
	}
	return d.runWithPolkit(ctx, config, update)
}

func (d Runner) runWithPolkit(ctx context.Context, config clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	info, err := os.Stat(d.Executable)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0022 != 0 {
		return models.NewError("installation", "VPN tunnel helper is missing")
	}
	if stat, ok := info.Sys().(*syscall.Stat_t); !ok || stat.Uid != 0 {
		return models.NewError("installation", "VPN tunnel helper must be owned by root")
	}
	dir, err := os.MkdirTemp("", "tungo-tunnel-")
	if err != nil {
		return models.NewError("ipc", "could not create tunnel helper pipe")
	}
	defer os.RemoveAll(dir)
	endpoint := filepath.Join(dir, "control.sock")
	l, err := net.ListenUnix("unix", &net.UnixAddr{Name: endpoint, Net: "unix"})
	if err != nil {
		return err
	}
	defer l.Close()
	if err = os.Chmod(endpoint, 0600); err != nil {
		return err
	}
	cmd := exec.Command("pkexec", d.Executable, "--socket", endpoint, "--uid", strconv.Itoa(os.Getuid()))
	cmd.Stdin, cmd.Stdout, cmd.Stderr = nil, io.Discard, io.Discard
	if cmd.Start() != nil {
		return models.NewError("authorization", "could not start polkit")
	}
	exited := make(chan error, 1)
	go func() { exited <- cmd.Wait() }()
	accepted := make(chan *net.UnixConn)
	acceptDone := make(chan struct{})
	defer close(acceptDone)
	go func() {
		for {
			c, e := l.AcceptUnix()
			if e != nil {
				return
			}
			uid, e := peerUID(c)
			if e == nil && uid == 0 {
				select {
				case accepted <- c:
				case <-acceptDone:
					c.Close()
				}
				return
			}
			c.Close()
		}
	}()
	var c *net.UnixConn
	select {
	case c = <-accepted:
	case <-ctx.Done():
		_ = cmd.Process.Kill()
		return nil
	case <-exited:
		return models.NewError("authorization", "polkit authorization was not granted")
	case <-time.After(3 * time.Minute):
		_ = cmd.Process.Kill()
		return models.NewError("authorization_timeout", "polkit authorization timed out")
	}
	defer c.Close()
	return runConnection(ctx, c, config, update)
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
		if dec.Decode(&e) != nil {
			return models.NewError("helper_lost", "lost contact with the tunnel helper")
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

func RunTunnelProcess(endpoint string, uid int) error {
	if os.Geteuid() != 0 || uid <= 0 {
		return errors.New("tunnel process requires root and an unprivileged owner")
	}
	c, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: endpoint, Net: "unix"})
	if err != nil {
		return err
	}
	defer c.Close()
	return serveConnection(c, uint32(uid))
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
	lock, err := os.OpenFile("/run/tungo-gui.lock", os.O_CREATE|os.O_RDWR|unix.O_NOFOLLOW, 0600)
	if err != nil {
		return finish(models.NewError("lock", "could not acquire tunnel helper lock"))
	}
	defer lock.Close()
	if unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB) != nil {
		return finish(models.NewError("helper_busy", "another tunnel process is running"))
	}
	dec := json.NewDecoder(io.LimitReader(c, profiles.MaxImportBytes+4096))
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	var raw json.RawMessage
	if dec.Decode(&raw) != nil {
		return finish(models.NewError("ipc", "invalid configuration message"))
	}
	config, err := profiles.Decode(raw)
	if err != nil {
		var safe *models.AppError
		if !errors.As(err, &safe) {
			safe = models.NewError("configuration", "VPN configuration validation failed")
		}
		return finish(safe)
	}
	_ = c.SetReadDeadline(time.Time{})
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	defer cancel()
	go func() { var stop string; _ = dec.Decode(&stop); cancel() }()
	ctx = journal.WithSessionLogs(ctx, func(entry models.JournalEntry) {
		if send(vpnconnection.TunnelEvent{Log: &entry}) != nil {
			cancel()
		}
	})
	err = vpnconnection.RunTunnel(ctx, config, func(s models.VPNConnectionSnapshot) {
		if send(vpnconnection.TunnelEvent{Snapshot: &s}) != nil {
			cancel()
		}
	}, clientconfig.Options{})
	var safe *models.AppError
	if err != nil && !errors.As(err, &safe) {
		safe = models.NewError("helper_failure", "VPN tunnel helper failed")
	}
	return finish(safe)
}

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
	info, err := os.Stat(d.Executable)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0022 != 0 {
		return models.NewError("installation", "Установите процесс туннеля: sudo ./install.sh из дистрибутива TunGo.")
	}
	if stat, ok := info.Sys().(*syscall.Stat_t); !ok || stat.Uid != 0 {
		return models.NewError("installation", "Процесс туннеля должен принадлежать root. Выполните sudo ./install.sh.")
	}
	dir, err := os.MkdirTemp("", "tungo-tunnel-")
	if err != nil {
		return models.NewError("ipc", "Не удалось создать канал процесса туннеля.")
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
		return models.NewError("authorization", "Не удалось запустить polkit. Установите polkit и графический агент авторизации.")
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
		return models.NewError("authorization", "Системные права не предоставлены.")
	case <-time.After(3 * time.Minute):
		_ = cmd.Process.Kill()
		return models.NewError("authorization_timeout", "Истекло время подтверждения прав.")
	}
	defer c.Close()
	_ = c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if json.NewEncoder(c).Encode(config) != nil {
		return models.NewError("ipc", "Не удалось передать конфигурацию процессу туннеля.")
	}
	_ = c.SetWriteDeadline(time.Time{})
	go func() {
		select {
		case <-ctx.Done():
			_ = c.SetWriteDeadline(time.Now().Add(time.Second))
			_ = json.NewEncoder(c).Encode("stop")
		case <-exited:
		}
	}()
	dec := json.NewDecoder(c)
	for {
		var e vpnconnection.TunnelEvent
		if dec.Decode(&e) != nil {
			return models.NewError("helper_lost", "Связь с процессом туннеля потеряна; дождитесь очистки сети.")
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
	owner, err := peerUID(c)
	if err != nil || owner != uint32(uid) {
		return errors.New("invalid tunnel process owner")
	}
	lock, err := os.OpenFile("/run/tungo-gui.lock", os.O_CREATE|os.O_RDWR|unix.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB) != nil {
		return errors.New("another tunnel process is running")
	}
	dec := json.NewDecoder(io.LimitReader(c, profiles.MaxImportBytes+4096))
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	var raw json.RawMessage
	if dec.Decode(&raw) != nil {
		return errors.New("invalid tunnel configuration")
	}
	config, err := profiles.Decode(raw)
	if err != nil {
		return err
	}
	_ = c.SetReadDeadline(time.Time{})
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	defer cancel()
	go func() { var stop string; _ = dec.Decode(&stop); cancel() }()
	send := vpnconnection.NewTunnelSender(c)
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
		safe = models.NewError("connection", "Не удалось запустить VPN.")
	}
	return send(vpnconnection.TunnelEvent{Done: true, Error: safe})
}

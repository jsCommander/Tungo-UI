//go:build windows

package windows

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"time"

	"golang.org/x/sys/windows"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/vpnconnection"
	clientconfig "tungo/vpn"
)

type Runner struct{}

func pipeToken(c net.Conn, client bool) (windows.Token, error) {
	h, ok := c.(interface{ Fd() uintptr })
	if !ok {
		return 0, errors.New("pipe does not expose a handle")
	}
	var pid uint32
	var err error
	if client {
		err = windows.GetNamedPipeClientProcessId(windows.Handle(h.Fd()), &pid)
	} else {
		err = windows.GetNamedPipeServerProcessId(windows.Handle(h.Fd()), &pid)
	}
	if err != nil {
		return 0, err
	}
	p, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if err != nil {
		return 0, err
	}
	defer windows.CloseHandle(p)
	var token windows.Token
	err = windows.OpenProcessToken(p, windows.TOKEN_QUERY, &token)
	return token, err
}
func (d Runner) Run(ctx context.Context, config clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	c, err := dialService(ctx)
	if err != nil {
		if ctx.Err() != nil {
			return nil
		}
		return models.NewError("installation", "installed Windows VPN service unavailable")
	}
	return runConnection(ctx, c, config, update)
}

func runConnection(ctx context.Context, c net.Conn, config clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	defer c.Close()
	if vpnconnection.BeginSession(c) != nil {
		return models.NewError("installation", "incompatible Windows VPN service")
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
		case <-finished:
			return
		case <-ctx.Done():
			_ = c.SetWriteDeadline(time.Now().Add(time.Second))
			_ = json.NewEncoder(c).Encode("stop")
		}
	}()
	decoder := json.NewDecoder(c)
	for {
		var e vpnconnection.TunnelEvent
		if decoder.Decode(&e) != nil {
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
func serveConnection(c net.Conn) error {
	decoder := json.NewDecoder(io.LimitReader(c, profiles.MaxSessionBytes+4096))
	_ = c.SetDeadline(time.Now().Add(8 * time.Second))
	raw, err := vpnconnection.ReadSession(c, decoder)
	if err != nil || raw == nil {
		return err
	}
	_ = c.SetDeadline(time.Time{})
	name, _ := windows.UTF16PtrFromString(`Global\TunGoTunnelProcess`)
	h, err := windows.CreateMutex(nil, false, name)
	if err != nil {
		return err
	}
	defer windows.CloseHandle(h)
	config, err := profiles.DecodeSession(raw)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() { var stop string; _ = decoder.Decode(&stop); cancel() }()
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
		safe = models.NewError("helper_failure", "VPN tunnel helper failed")
	}
	return send(vpnconnection.TunnelEvent{Done: true, Error: safe})
}

//go:build windows

package windows

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"time"

	"github.com/Microsoft/go-winio"
	"golang.org/x/sys/windows"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/vpnconnection"
	clientconfig "tungo/vpn"
)

type Runner struct{ Executable string }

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
	u, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		return err
	}
	var nonce [16]byte
	if _, err = rand.Read(nonce[:]); err != nil {
		return err
	}
	endpoint := `\\.\pipe\tungo-tunnel-` + hex.EncodeToString(nonce[:])
	l, err := winio.ListenPipe(endpoint, &winio.PipeConfig{SecurityDescriptor: "D:P(A;;GA;;;" + u.User.Sid.String() + ")", InputBufferSize: 65536, OutputBufferSize: 65536})
	if err != nil {
		return err
	}
	defer l.Close()
	verb, _ := windows.UTF16PtrFromString("runas")
	file, _ := windows.UTF16PtrFromString(d.Executable)
	args, _ := windows.UTF16PtrFromString("--socket " + windows.EscapeArg(endpoint))
	if windows.ShellExecute(0, verb, file, args, nil, windows.SW_HIDE) != nil {
		return models.NewError("authorization", "Windows не предоставила права администратора.")
	}
	accepted := make(chan net.Conn)
	acceptDone := make(chan struct{})
	defer close(acceptDone)
	go func() {
		for {
			c, e := l.Accept()
			if e != nil {
				return
			}
			t, e := pipeToken(c, true)
			if e == nil {
				owner, e := t.GetTokenUser()
				valid := e == nil && t.IsElevated() && owner.User.Sid.Equals(u.User.Sid)
				t.Close()
				if valid {
					select {
					case accepted <- c:
					case <-acceptDone:
						c.Close()
					}
					return
				}
			}
			c.Close()
		}
	}()
	var c net.Conn
	select {
	case c = <-accepted:
	case <-ctx.Done():
		return nil
	case <-time.After(3 * time.Minute):
		return models.NewError("authorization_timeout", "Истекло время запуска процесса туннеля.")
	}
	defer c.Close()
	_ = c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if json.NewEncoder(c).Encode(config) != nil {
		return models.NewError("ipc", "Не удалось передать конфигурацию процессу туннеля.")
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
func RunTunnelProcess(endpoint string, _ int) error {
	if !windows.GetCurrentProcessToken().IsElevated() {
		return errors.New("tunnel process is not elevated")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	c, err := winio.DialPipeContext(ctx, endpoint)
	cancel()
	if err != nil {
		return err
	}
	defer c.Close()
	token, err := pipeToken(c, false)
	if err != nil {
		return err
	}
	defer token.Close()
	owner, err := token.GetTokenUser()
	if err != nil {
		return err
	}
	me, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil || !me.User.Sid.Equals(owner.User.Sid) {
		return errors.New("tunnel process owner mismatch")
	}
	name, _ := windows.UTF16PtrFromString(`Global\TunGoTunnelProcess`)
	h, err := windows.CreateMutex(nil, false, name)
	if err != nil {
		return err
	}
	defer windows.CloseHandle(h)
	decoder := json.NewDecoder(io.LimitReader(c, profiles.MaxImportBytes+4096))
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	var raw json.RawMessage
	if decoder.Decode(&raw) != nil {
		return errors.New("invalid configuration")
	}
	config, err := profiles.Decode(raw)
	if err != nil {
		return err
	}
	_ = c.SetReadDeadline(time.Time{})
	ctx, cancel = context.WithCancel(context.Background())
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
		safe = models.NewError("connection", "Не удалось запустить VPN.")
	}
	return send(vpnconnection.TunnelEvent{Done: true, Error: safe})
}

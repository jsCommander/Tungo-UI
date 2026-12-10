//go:build darwin

package macos

import (
	"bufio"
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
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo/vpn"
)

type Runner struct{ Executable string }

// Run creates a private Unix callback socket. Only a root peer receives the
// configuration. Secrets never appear in argv, AppleScript, environment or files.
func (d Runner) Run(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	if err := networkAvailable(); err != nil {
		return err
	}
	directory, err := os.MkdirTemp("", "tungo-")
	if err != nil {
		return models.NewError("ipc", "Не удалось создать защищённый канал VPN.")
	}
	defer os.RemoveAll(directory) // Only this invocation's fresh private directory.
	socket := filepath.Join(directory, "control.sock")
	listener, err := net.ListenUnix("unix", &net.UnixAddr{Name: socket, Net: "unix"})
	if err != nil {
		return models.NewError("ipc", "Не удалось открыть защищённый канал VPN.")
	}
	defer listener.Close()
	if err := os.Chmod(socket, 0600); err != nil {
		return models.NewError("ipc", "Не удалось защитить канал VPN.")
	}
	command := "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin " + shellQuote(d.Executable) + " --socket " + shellQuote(socket) + " --uid " + strconv.Itoa(os.Getuid())
	script := "do shell script " + strconv.Quote(command) + " with administrator privileges"
	prompt := exec.Command("/usr/bin/osascript", "-e", script)
	prompt.Stdout, prompt.Stderr = io.Discard, io.Discard
	if err := prompt.Start(); err != nil {
		return models.NewError("authorization", "Не удалось показать системный запрос прав macOS.")
	}
	promptDone := make(chan error, 1)
	go func() { promptDone <- prompt.Wait() }()
	accepted := make(chan *net.UnixConn)
	acceptDone := make(chan struct{})
	defer close(acceptDone)
	go func() {
		for {
			conn, err := listener.AcceptUnix()
			if err != nil {
				return
			}
			uid, err := peerUID(conn)
			if err != nil || uid != 0 {
				conn.Close()
				continue
			}
			select {
			case accepted <- conn:
			case <-acceptDone:
				conn.Close()
			}
			return
		}
	}()
	var conn *net.UnixConn
	select {
	case conn = <-accepted:
	case <-ctx.Done():
		// A late authorization cannot start a tunnel: its callback socket is removed.
		_ = prompt.Process.Kill()
		<-promptDone
		return nil
	case <-promptDone:
		return models.NewError("authorization", "Запуск отменён или macOS не предоставила права. Нажмите кнопку для повторной попытки.")
	case <-time.After(3 * time.Minute):
		_ = prompt.Process.Kill()
		<-promptDone
		return models.NewError("authorization_timeout", "Истекло время ожидания системного подтверждения.")
	}
	defer conn.Close()
	if ctx.Err() != nil {
		return nil
	}
	conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if json.NewEncoder(conn).Encode(config) != nil {
		return models.NewError("ipc", "Не удалось передать конфигурацию VPN.")
	}
	conn.SetWriteDeadline(time.Time{})
	events := make(chan vpnconnection.TunnelEvent, 1)
	go func() {
		scanner := bufio.NewScanner(conn)
		scanner.Buffer(make([]byte, 4096), 65536)
		for {
			var event vpnconnection.TunnelEvent
			if !scanner.Scan() || json.Unmarshal(scanner.Bytes(), &event) != nil {
				event = vpnconnection.TunnelEvent{Done: true, Error: models.NewError("helper_lost", "Связь с сетевым процессом потеряна. Дождитесь очистки сети перед повторным запуском.")}
			}
			select {
			case events <- event:
			case <-acceptDone:
				return
			}
			if event.Done {
				return
			}
		}
	}()
	cancelled := ctx.Done()
	var cleanupTimer <-chan time.Time
	for {
		select {
		case event := <-events:
			if event.Log != nil {
				journal.ForwardSessionLog(ctx, *event.Log)
			}
			if event.Done {
				// The tunnel process reports Done only after Session.Wait and cleanup.
				if event.Error != nil {
					return event.Error
				}
				return nil
			}
			if event.Snapshot != nil {
				update(*event.Snapshot)
			}
		case <-cancelled:
			cancelled = nil
			conn.SetWriteDeadline(time.Now().Add(time.Second))
			_ = json.NewEncoder(conn).Encode("stop")
			cleanupTimer = time.After(30 * time.Second)
		case <-cleanupTimer:
			return models.NewError("cleanup_timeout", "Сетевой процесс не подтвердил отключение. Не запускайте второй VPN до завершения очистки.")
		}
	}
}

// RunTunnelProcess exposes no filesystem or shell API. It accepts one normalized WSS
// configuration and one stop command over a verified same-user Unix peer.
func RunTunnelProcess(socket string, uid int) error {
	if os.Geteuid() != 0 || uid <= 0 {
		return errors.New("tunnel process requires root and an unprivileged owner")
	}
	conn, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: socket, Net: "unix"})
	if err != nil {
		return err
	}
	defer conn.Close()
	peer, err := peerUID(conn)
	if err != nil || peer != uint32(uid) {
		return errors.New("invalid IPC owner")
	}
	send := vpnconnection.NewTunnelSender(conn)
	finish := func(err *models.AppError) error { return send(vpnconnection.TunnelEvent{Done: true, Error: err}) }
	conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	decoder := json.NewDecoder(io.LimitReader(conn, profiles.MaxImportBytes+1024))
	var raw json.RawMessage
	if decoder.Decode(&raw) != nil {
		return finish(models.NewError("ipc", "Повреждено сообщение конфигурации."))
	}
	config, err := profiles.Decode(raw)
	if err != nil {
		var safe *models.AppError
		errors.As(err, &safe)
		return finish(safe)
	}
	conn.SetReadDeadline(time.Time{})
	// No network mutations before taking the global lock and checking existing VPNs.
	lock, err := os.OpenFile("/var/run/tungo-gui.lock", os.O_CREATE|os.O_RDWR|unix.O_NOFOLLOW, 0600)
	if err != nil {
		return finish(models.NewError("lock", "Не удалось получить блокировку сетевого процесса."))
	}
	defer lock.Close()
	if unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB) != nil {
		return finish(models.NewError("busy", "Другой экземпляр TunGo уже управляет VPN."))
	}
	if err := networkAvailable(); err != nil {
		return finish(err.(*models.AppError))
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	defer cancel()
	ctx = journal.WithSessionLogs(ctx, func(entry models.JournalEntry) {
		if send(vpnconnection.TunnelEvent{Log: &entry}) != nil {
			cancel()
		}
	})
	go func() { var stop string; _ = decoder.Decode(&stop); cancel() }()
	err = vpnconnection.RunTunnel(ctx, config, func(snapshot models.VPNConnectionSnapshot) {
		if send(vpnconnection.TunnelEvent{Snapshot: &snapshot}) != nil {
			cancel()
		}
	}, vpn.Options{})
	var safe *models.AppError
	if err != nil && !errors.As(err, &safe) {
		safe = models.NewError("connection", "Сетевой процесс завершился с ошибкой.")
	}
	return finish(safe)
}

func peerUID(conn *net.UnixConn) (uint32, error) {
	raw, err := conn.SyscallConn()
	if err != nil {
		return 0, err
	}
	var uid uint32
	var credentialErr error
	err = raw.Control(func(fd uintptr) {
		credentials, e := unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
		credentialErr = e
		if e == nil {
			uid = credentials.Uid
		}
	})
	return uid, errors.Join(err, credentialErr)
}

func networkAvailable() error {
	if exec.Command("/usr/bin/pgrep", "-x", "tungo").Run() == nil {
		return models.NewError("vpn_conflict", "Уже работает TunGo в терминале. Отключите его перед подключением в приложении.")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "/sbin/route", "-n", "get", "1.1.1.1").Output()
	if err == nil {
		for line := range strings.SplitSeq(string(out), "\n") {
			fields := strings.Fields(line)
			if len(fields) == 2 && fields[0] == "interface:" && strings.HasPrefix(fields[1], "utun") {
				return models.NewError("vpn_conflict", "Уже работает другой VPN. Отключите его перед подключением TunGo.")
			}
		}
	}
	return nil
}

func shellQuote(s string) string { return "'" + strings.ReplaceAll(s, "'", "'\"'\"'") + "'" }

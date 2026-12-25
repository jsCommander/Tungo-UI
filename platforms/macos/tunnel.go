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

func (d Runner) Run(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	if err := networkAvailable(); err != nil {
		return err
	}
	controller, err := d.networkExtensionController()
	if err != nil {
		return err
	}
	if controller == "" {
		return d.runLaunchd(ctx, config, update)
	}
	return runNetworkExtension(ctx, controller, config, update)
}

func (d Runner) networkExtensionController() (string, error) {
	controller := filepath.Join(filepath.Dir(d.Executable), "TunGoNetworkExtension")
	if _, err := os.Stat(controller); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return "", nil
		}
		return "", models.NewError("installation", "could not find the macOS Network Extension controller")
	}
	return controller, nil
}

// The extension calls back over a private Unix socket. Only a root peer
// receives the configuration, which never goes through the command line.
func runNetworkExtension(ctx context.Context, controller string, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) (runErr error) {
	directory, err := os.MkdirTemp("", "tungo-")
	if err != nil {
		return models.NewError("ipc", "could not create VPN socket directory")
	}
	defer os.RemoveAll(directory) // Only this invocation's fresh private directory.
	socket := filepath.Join(directory, "control.sock")
	listener, err := net.ListenUnix("unix", &net.UnixAddr{Name: socket, Net: "unix"})
	if err != nil {
		return models.NewError("ipc", "could not listen on VPN socket")
	}
	defer listener.Close()
	if err := os.Chmod(socket, 0600); err != nil {
		return models.NewError("ipc", "could not restrict VPN socket permissions")
	}
	uid := strconv.Itoa(os.Getuid())
	prompt := exec.Command(controller, "--network-extension-control", socket, uid)
	control, err := prompt.StdinPipe()
	if err != nil {
		return models.NewError("ipc", "could not create the Network Extension control pipe")
	}
	defer control.Close()
	prompt.Stdout, prompt.Stderr = io.Discard, io.Discard
	if err := prompt.Start(); err != nil {
		return models.NewError("installation", "could not start the macOS VPN controller")
	}
	promptDone := make(chan struct{})
	go func() {
		_ = prompt.Wait()
		close(promptDone)
	}()
	defer func() {
		// Closing stdin also stops the system VPN if the backend crashes.
		_ = control.Close()
		select {
		case <-promptDone:
			if prompt.ProcessState.ExitCode() == 5 {
				runErr = models.NewError("cleanup_timeout", "macOS did not confirm the VPN stopped")
			}
		case <-time.After(12 * time.Second):
			_ = prompt.Process.Kill()
			runErr = models.NewError("cleanup_timeout", "macOS VPN controller did not finish")
		}
	}()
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
		return nil
	case <-promptDone:
		switch prompt.ProcessState.ExitCode() {
		case 2:
			return models.NewError("macos_extension_approval", "macOS requires Network Extension approval")
		case 3:
			return models.NewError("macos_extension_reboot", "macOS requires a restart to update the Network Extension")
		case 4:
			return models.NewError("macos_extension_location", "move TunGo to Applications to enable the Network Extension")
		case 6:
			return models.NewError("vpn_conflict", "a TunGo Network Extension connection is already active")
		default:
			return models.NewError("authorization", "could not activate the macOS Network Extension or VPN configuration")
		}
	case <-time.After(3 * time.Minute):
		return models.NewError("authorization_timeout", "macOS authorization timed out")
	}
	defer conn.Close()
	return runTunnelClient(ctx, conn, config, update)
}

func runTunnelClient(ctx context.Context, conn net.Conn, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	if ctx.Err() != nil {
		return nil
	}
	conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if json.NewEncoder(conn).Encode(config) != nil {
		return models.NewError("ipc", "could not send VPN configuration")
	}
	conn.SetWriteDeadline(time.Time{})
	events := make(chan vpnconnection.TunnelEvent, 1)
	done := make(chan struct{})
	defer close(done)
	go func() {
		scanner := bufio.NewScanner(conn)
		scanner.Buffer(make([]byte, 4096), 65536)
		for {
			var event vpnconnection.TunnelEvent
			var readErr error
			if scanner.Scan() {
				readErr = json.Unmarshal(scanner.Bytes(), &event)
			} else if readErr = scanner.Err(); readErr == nil {
				readErr = io.EOF
			}
			if readErr != nil {
				event = vpnconnection.TunnelEvent{Done: true, Error: vpnconnection.LostHelper(readErr)}
			}
			select {
			case events <- event:
			case <-done:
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
			return models.NewError("cleanup_timeout", "tunnel helper did not confirm network cleanup")
		}
	}
}

// CheckService verifies the installed helper and performs an unprivileged probe.
func CheckService() error {
	exe, err := os.Executable()
	if err != nil || os.Geteuid() == 0 {
		return errors.New("service check requires a regular user")
	}
	if err := (Runner{Executable: exe}).checkLaunchd(); err != nil {
		return errors.New("launchd service not ready")
	}
	conn, err := net.DialTimeout("unix", launchdSocket, 5*time.Second)
	if err != nil {
		return err
	}
	if uid, err := peerUID(conn.(*net.UnixConn)); err != nil || uid != 0 {
		conn.Close()
		return errors.New("invalid VPN service identity")
	}
	return vpnconnection.ProbeService(conn)
}

// RunLaunchdTunnel receives a connected Unix socket on stdin from launchd.
func RunLaunchdTunnel(uid int) error {
	if os.Geteuid() != 0 || uid <= 0 {
		return errors.New("tunnel service requires root and an unprivileged owner")
	}
	conn, err := net.FileConn(os.Stdin)
	if err != nil {
		return err
	}
	defer conn.Close()
	local, ok := conn.(*net.UnixConn)
	if !ok {
		return errors.New("tunnel service requires a Unix connection")
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	defer cancel()
	return serveTunnelConnection(ctx, local, uid, vpn.Options{})
}

// RunNetworkExtensionTunnel uses the same connection protocol as the standalone
// helper. The Network Extension supplies the packet adapter and owns the TUN.
func RunNetworkExtensionTunnel(ctx context.Context, socket string, uid int, factory vpn.TunFactory) error {
	if factory == nil {
		return errors.New("missing Network Extension packet adapter")
	}
	return runTunnelProcess(ctx, socket, uid, vpn.Options{TunFactory: factory})
}

func runTunnelProcess(parent context.Context, socket string, uid int, options vpn.Options) error {
	if os.Geteuid() != 0 || uid <= 0 {
		return errors.New("tunnel process requires root and an unprivileged owner")
	}
	conn, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: socket, Net: "unix"})
	if err != nil {
		return err
	}
	defer conn.Close()
	return serveTunnelConnection(parent, conn, uid, options)
}

func serveTunnelConnection(parent context.Context, conn *net.UnixConn, uid int, options vpn.Options) error {
	peer, err := peerUID(conn)
	if err != nil || peer != uint32(uid) {
		return errors.New("invalid IPC owner")
	}
	send := vpnconnection.NewTunnelSender(conn)
	finish := func(err *models.AppError) error { return send(vpnconnection.TunnelEvent{Done: true, Error: err}) }
	conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	decoder := json.NewDecoder(io.LimitReader(conn, profiles.MaxSessionBytes+1024))
	var raw json.RawMessage
	if decoder.Decode(&raw) != nil {
		return finish(models.NewError("ipc", "invalid configuration message"))
	}
	if handled, err := vpnconnection.AnswerProbe(conn, raw); handled {
		return err
	}
	config, err := profiles.DecodeSession(raw)
	if err != nil {
		var safe *models.AppError
		errors.As(err, &safe)
		return finish(safe)
	}
	conn.SetReadDeadline(time.Time{})
	// No network mutations before taking the global lock and checking existing VPNs.
	lock, err := lockTunnel()
	if errors.Is(err, unix.EWOULDBLOCK) {
		return finish(models.NewError("helper_busy", "another TunGo instance owns the VPN"))
	}
	if err != nil {
		return finish(models.NewError("lock", "could not acquire tunnel helper lock"))
	}
	defer lock.Close()
	if err := networkAvailable(); err != nil {
		return finish(err.(*models.AppError))
	}
	ctx, cancel := context.WithCancel(parent)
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
	}, options)
	var safe *models.AppError
	if err != nil && !errors.As(err, &safe) {
		safe = models.NewError("helper_failure", "VPN tunnel helper failed")
	}
	return errors.Join(err, finish(safe))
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
		return models.NewError("vpn_conflict", "TunGo CLI is already running")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "/sbin/route", "-n", "get", "1.1.1.1").Output()
	if err == nil {
		for line := range strings.SplitSeq(string(out), "\n") {
			fields := strings.Fields(line)
			if len(fields) == 2 && fields[0] == "interface:" && strings.HasPrefix(fields[1], "utun") {
				return models.NewError("vpn_conflict", "another VPN is already active")
			}
		}
	}
	return nil
}

//go:build windows

package windows

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/Microsoft/go-winio"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
	"tungo-app/vpn-backend/services/vpnconnection"
)

const serviceName = "TunGoVPN"
const servicePipe = `\\.\pipe\TunGoVPN-v1`

func installedHelper(path string) bool {
	dir, err := windows.KnownFolderPath(windows.FOLDERID_ProgramFiles, 0)
	return err == nil && strings.EqualFold(filepath.Clean(path), filepath.Join(dir, "TunGo", "tungo-tunnel.exe"))
}

// Query only the status: ordinary users cannot open SCM with all access.
func dialService(ctx context.Context) (net.Conn, error) {
	manager, err := windows.OpenSCManager(nil, nil, windows.SC_MANAGER_CONNECT)
	if err != nil {
		return nil, err
	}
	defer windows.CloseServiceHandle(manager)
	name, _ := windows.UTF16PtrFromString(serviceName)
	handle, err := windows.OpenService(manager, name, windows.SERVICE_QUERY_STATUS)
	if err != nil {
		return nil, err
	}
	defer windows.CloseServiceHandle(handle)
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	conn, err := winio.DialPipeAccess(ctx, servicePipe, windows.FILE_GENERIC_READ|windows.FILE_WRITE_DATA)
	if err != nil {
		return nil, err
	}
	var pid uint32
	fd, ok := conn.(interface{ Fd() uintptr })
	status, err := (&mgr.Service{Handle: handle}).Query()
	if !ok || err != nil || status.State != svc.Running || status.ProcessId == 0 ||
		windows.GetNamedPipeServerProcessId(windows.Handle(fd.Fd()), &pid) != nil || pid != status.ProcessId {
		conn.Close()
		return nil, errors.New("unexpected Windows tunnel service")
	}
	return conn, nil
}

type tunnelService struct{ owner *windows.SID }

func (s tunnelService) Execute(_ []string, requests <-chan svc.ChangeRequest, reports chan<- svc.Status) (bool, uint32) {
	reports <- svc.Status{State: svc.StartPending}
	// 0x12008b grants read and write-data, excluding create-pipe-instance.
	listener, err := winio.ListenPipe(servicePipe, &winio.PipeConfig{
		SecurityDescriptor: "D:P(A;;GA;;;SY)(A;;0x12008b;;;" + s.owner.String() + ")",
		InputBufferSize:    65536, OutputBufferSize: 65536,
	})
	if err != nil {
		return false, 1
	}
	defer listener.Close()
	done := make(chan struct{})
	stop := make(chan struct{})
	go func() {
		defer close(done)
		for {
			c, err := listener.Accept()
			if err != nil {
				return
			}
			s.handle(c, stop)
		}
	}()
	running := svc.Status{State: svc.Running, Accepts: svc.AcceptStop | svc.AcceptShutdown}
	reports <- running
	for {
		select {
		case <-done:
			return false, 1
		case request := <-requests:
			switch request.Cmd {
			case svc.Interrogate:
				reports <- running
			case svc.Stop, svc.Shutdown:
				reports <- svc.Status{State: svc.StopPending, WaitHint: 30000}
				close(stop)
				listener.Close()
				<-done
				return false, 0
			}
		}
	}
}

func (s tunnelService) handle(c net.Conn, stop <-chan struct{}) {
	defer c.Close()
	token, err := pipeToken(c, true)
	if err != nil {
		return
	}
	defer token.Close()
	user, err := token.GetTokenUser()
	if err != nil || !user.User.Sid.Equals(s.owner) {
		return
	}
	finished := make(chan struct{})
	defer close(finished)
	go func() {
		select {
		case <-stop:
			c.Close()
		case <-finished:
		}
	}()
	_ = serveConnection(c)
}

func ServiceCommand(command, owner string) error {
	if command == "--check-service" {
		if windows.GetCurrentProcessToken().IsElevated() {
			return errors.New("service check requires a regular user")
		}
		c, err := dialService(context.Background())
		if err != nil {
			return err
		}
		return vpnconnection.ProbeService(c)
	}
	path, err := os.Executable()
	if err != nil || !installedHelper(path) || !windows.GetCurrentProcessToken().IsElevated() {
		return errors.New("invalid service installation path or permissions")
	}
	if command == "--service" || command == "--install-service" {
		sid, err := windows.StringToSid(owner)
		if err != nil || sid.String() != owner || !sid.IsValid() {
			return errors.New("invalid Windows VPN service owner")
		}
		if command == "--service" {
			return svc.Run(serviceName, tunnelService{sid})
		}
	}
	manager, err := mgr.Connect()
	if err != nil {
		return err
	}
	defer manager.Disconnect()
	service, err := manager.OpenService(serviceName)
	if err == nil {
		defer service.Close()
		config, err := service.Config()
		if err != nil || !strings.HasPrefix(config.BinaryPathName, windows.EscapeArg(path)+" --service ") {
			return errors.New("unexpected service configuration")
		}
		status, err := service.Query()
		if err != nil {
			return err
		}
		if status.State != svc.Stopped {
			if _, err := service.Control(svc.Stop); err != nil {
				return err
			}
			if err := waitState(service, svc.Stopped); err != nil {
				return err
			}
		}
		if command == "--remove-service" {
			return service.Delete()
		}
		if command == "--stop-service" {
			return nil
		}
		config.BinaryPathName = windows.EscapeArg(path) + " --service " + owner
		config.StartType = mgr.StartAutomatic
		if err := service.UpdateConfig(config); err != nil {
			return err
		}
	} else if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
		if command != "--install-service" {
			return nil
		}
		service, err = manager.CreateService(serviceName, path, mgr.Config{
			DisplayName: "TunGo VPN", StartType: mgr.StartAutomatic,
		}, "--service", owner)
		if err != nil {
			return err
		}
		defer service.Close()
	} else {
		return err
	}
	if err := service.Start(); err != nil {
		return err
	}
	return waitState(service, svc.Running)
}

func waitState(service *mgr.Service, desired svc.State) error {
	for deadline := time.Now().Add(30 * time.Second); time.Now().Before(deadline); {
		state, err := service.Query()
		if err != nil {
			return err
		}
		if state.State == desired {
			return nil
		}
		time.Sleep(100 * time.Millisecond)
	}
	return errors.New("Windows service state change timed out")
}

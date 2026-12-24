package installer

import (
	"context"
	"errors"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
	"unsafe"

	"github.com/Microsoft/go-winio"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
)

const (
	pipePrefix   = `\\.\pipe\TunGoSetup-`
	uninstallKey = `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\io.github.jscommander.tungo`
)

func elevated() bool { return windows.GetCurrentProcessToken().IsElevated() }

func confirmRemoval() bool {
	result, err := windows.MessageBox(0, windows.StringToUTF16Ptr("Uninstall TunGo? Profiles will be kept."), windows.StringToUTF16Ptr("TunGo"), windows.MB_YESNO|windows.MB_ICONQUESTION|windows.MB_DEFBUTTON2)
	const idYes = 6 // Win32 MessageBox IDYES
	return err == nil && result == idYes
}

func powershell(script string) *exec.Cmd {
	dir, err := windows.GetSystemDirectory()
	if err != nil {
		panic(err)
	}
	return exec.Command(filepath.Join(dir, `WindowsPowerShell\v1.0\powershell.exe`), "-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference='Stop'; "+script)
}

func literal(s string) string { return "'" + strings.ReplaceAll(s, "'", "''") + "'" }

func launch(action string) int {
	path, err := os.Executable()
	if err != nil {
		return failed
	}
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		return failed
	}
	id := channelID()
	listener, err := winio.ListenPipe(pipePrefix+id, &winio.PipeConfig{
		SecurityDescriptor: "D:P(A;;GA;;;BA)(A;;GA;;;SY)(A;;GA;;;" + user.User.Sid.String() + ")",
	})
	if err != nil {
		return failed
	}
	args := "--worker " + action + " " + id + ":" + user.User.Sid.String()
	// SHELLEXECUTEINFOW, with SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC.
	var info struct {
		size, mask                        uint32
		window                            uintptr
		verb, file, parameters, directory *uint16
		show                              int32
		instance, item, class, key        uintptr
		hotkey                            uint32
		icon                              uintptr
		process                           windows.Handle
	}
	info.size = uint32(unsafe.Sizeof(info))
	info.mask = 0x40 | 0x100
	info.verb = windows.StringToUTF16Ptr("runas")
	info.file = windows.StringToUTF16Ptr(path)
	info.parameters = windows.StringToUTF16Ptr(args)
	shell := windows.NewLazySystemDLL("shell32.dll").NewProc("ShellExecuteExW")
	ok, _, err := shell.Call(uintptr(unsafe.Pointer(&info)))
	if ok == 0 || info.process == 0 {
		listener.Close()
		if errors.Is(err, windows.ERROR_CANCELLED) {
			return cancelled
		}
		return failed
	}
	defer windows.CloseHandle(info.process)
	pid, err := windows.GetProcessId(info.process)
	if err != nil {
		listener.Close()
		return failed
	}
	return relay(listener, func(c net.Conn) bool {
		h, ok := c.(interface{ Fd() uintptr })
		var client uint32
		return ok && windows.GetNamedPipeClientProcessId(windows.Handle(h.Fd()), &client) == nil && client == pid
	}, func() int {
		var code uint32
		if _, err := windows.WaitForSingleObject(info.process, windows.INFINITE); err != nil || windows.GetExitCodeProcess(info.process, &code) != nil {
			return failed
		}
		return int(code)
	})
}

func busy() bool {
	h, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return true
	}
	defer windows.CloseHandle(h)
	var p windows.ProcessEntry32
	p.Size = uint32(unsafe.Sizeof(p))
	for err = windows.Process32First(h, &p); err == nil; err = windows.Process32Next(h, &p) {
		switch strings.ToLower(windows.UTF16ToString(p.ExeFile[:])) {
		case "tungo.exe", "tungo-backend.exe":
			return true
		}
	}
	return !errors.Is(err, windows.ERROR_NO_MORE_FILES)
}

func worker(data []byte, extension bool, action, channel string) int {
	id, owner, ok := strings.Cut(channel, ":")
	sid, err := windows.StringToSid(owner)
	if !ok || !validID(id) || err != nil || !sid.IsValid() || sid.String() != owner || extension {
		return denied
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, err := winio.DialPipeContext(ctx, pipePrefix+id)
	if err != nil {
		return failed
	}
	defer conn.Close()
	r := report{conn}
	r.step("system", 10, "Administrator approval granted.")
	programs, err := windows.KnownFolderPath(windows.FOLDERID_ProgramFiles, 0)
	if err != nil {
		return failed
	}
	menu, err := windows.KnownFolderPath(windows.FOLDERID_CommonPrograms, 0)
	if err != nil {
		return failed
	}
	dir := filepath.Join(programs, "TunGo")
	link := filepath.Join(menu, "TunGo.lnk")
	helper := filepath.Join(dir, "tungo-tunnel.exe")
	if busy() {
		return running
	}
	lock, err := windows.CreateMutex(nil, false, windows.StringToUTF16Ptr(`Global\TunGoSetup`))
	if lock != 0 {
		defer windows.CloseHandle(lock)
	}
	if err != nil {
		return failed
	}
	if checkDestination(dir, "TunGo.exe", "tungo-backend.exe") != nil {
		r.step("log", 0, "Unexpected files at the TunGo installation path.")
		return failed
	}
	manager, err := mgr.Connect()
	if err != nil {
		return failed
	}
	defer manager.Disconnect()
	serviceOwner := func() (string, error) {
		s, err := manager.OpenService("TunGoVPN")
		if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
			return "", nil
		}
		if err != nil {
			return "", err
		}
		defer s.Close()
		cfg, err := s.Config()
		old, ok := strings.CutPrefix(cfg.BinaryPathName, windows.EscapeArg(helper)+" --service ")
		if err != nil || !ok {
			return "", errors.New("unexpected service")
		}
		return old, nil
	}
	previous, err := serviceOwner()
	if err != nil {
		return failed
	}
	stop := func() error {
		if busy() {
			return errors.New("TunGo is running")
		}
		s, err := manager.OpenService("TunGoVPN")
		if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
			return nil
		}
		if err != nil {
			return err
		}
		defer s.Close()
		status, err := s.Query()
		if err != nil || status.State == svc.Stopped {
			return err
		}
		if _, err = s.Control(svc.Stop); err != nil {
			return err
		}
		for deadline := time.Now().Add(30 * time.Second); time.Now().Before(deadline); {
			status, err = s.Query()
			if err != nil || status.State == svc.Stopped {
				return err
			}
			time.Sleep(150 * time.Millisecond)
		}
		return errors.New("service stop timed out")
	}
	removeService := func() error {
		s, err := manager.OpenService("TunGoVPN")
		if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
			return nil
		}
		if err != nil {
			return err
		}
		defer s.Close()
		return s.Delete()
	}
	if action == "remove" {
		r.step("remove", 70, "Removing TunGo and its VPN service.")
		if stop() != nil || removeService() != nil {
			return failed
		}
		path := filepath.Join(dir, "TunGoMaintenance.exe")
		if exe, err := os.Executable(); err == nil && strings.EqualFold(exe, path) {
			deferred := filepath.Join(programs, "TunGo-"+id+".old")
			if os.Rename(path, deferred) != nil || windows.MoveFileEx(windows.StringToUTF16Ptr(deferred), nil, windows.MOVEFILE_DELAY_UNTIL_REBOOT) != nil {
				return failed
			}
		}
		if os.RemoveAll(dir) != nil {
			return failed
		}
		return unregister(link)
	}
	return r.stage(data, dir, func(stage string) int {
		if busy() {
			return running
		}
		return r.replace(transaction{target: dir, stop: stop, configure: func() error {
			if err := command(helper, "--install-service", owner); err != nil {
				return err
			}
			return register(dir, link)
		}, undo: func() error {
			if previous != "" {
				return command(helper, "--install-service", previous)
			}
			if _, err := os.Stat(dir); os.IsNotExist(err) {
				unregister(link)
			}
			return removeService()
		}}, stage)
	})
}

func register(dir, link string) error {
	app := filepath.Join(dir, "TunGo.exe")
	if err := powershell("$l=(New-Object -ComObject WScript.Shell).CreateShortcut(" + literal(link) + "); $l.TargetPath=" + literal(app) + "; $l.Save()").Run(); err != nil {
		return err
	}
	key, _, err := registry.CreateKey(registry.LOCAL_MACHINE, uninstallKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer key.Close()
	for k, v := range map[string]string{"DisplayName": "TunGo", "DisplayIcon": app, "UninstallString": windows.EscapeArg(filepath.Join(dir, "TunGoMaintenance.exe")) + " --remove"} {
		if err := key.SetStringValue(k, v); err != nil {
			return err
		}
	}
	return nil
}

func unregister(link string) int {
	if err := os.Remove(link); err != nil && !os.IsNotExist(err) {
		return failed
	}
	if err := registry.DeleteKey(registry.LOCAL_MACHINE, uninstallKey); err != nil && !errors.Is(err, registry.ErrNotExist) {
		return failed
	}
	return 0
}

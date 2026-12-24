package installer

import (
	"errors"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

const appDir = "/Applications/TunGo.app"

func elevated() bool { return os.Geteuid() == 0 }

func confirmRemoval() bool { return false }

func launch(action string) int {
	path, err := os.Executable()
	if err != nil {
		return failed
	}
	id := channelID()
	dir := "/private/tmp/tungo-" + id
	if os.Mkdir(dir, 0700) != nil {
		return failed
	}
	defer os.Remove(dir)
	listener, err := net.Listen("unix", dir+"/events")
	if err != nil {
		return failed
	}
	const script = `on run argv
set tool to quoted form of item 1 of argv
set operation to quoted form of item 2 of argv
set channel to quoted form of item 3 of argv
try
do shell script tool & " --worker " & operation & " " & channel with administrator privileges
return 0
on error number n
if n is -128 then return 126
return n
end try
end run`
	return relay(listener, rootPeer, func() int {
		output, err := exec.Command("/usr/bin/osascript", "-e", script, path, action, id).Output()
		if err != nil {
			return failed
		}
		code, err := strconv.Atoi(strings.TrimSpace(string(output)))
		if err != nil || code < 0 || code > 127 {
			return failed
		}
		return code
	})
}

func rootPeer(c net.Conn) bool {
	raw, err := c.(*net.UnixConn).SyscallConn()
	if err != nil {
		return false
	}
	root := false
	err = raw.Control(func(fd uintptr) {
		cred, err := unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
		root = err == nil && cred.Uid == 0
	})
	return err == nil && root
}

func worker(data []byte, extension bool, action, id string) int {
	if !validID(id) {
		return denied
	}
	dir := "/private/tmp/tungo-" + id
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() || info.Mode().Perm() != 0700 {
		return denied
	}
	uid := info.Sys().(*syscall.Stat_t).Uid
	if uid == 0 {
		return denied
	}
	conn, err := net.DialTimeout("unix", dir+"/events", 5*time.Second)
	if err != nil {
		return failed
	}
	defer conn.Close()
	r := report{conn}
	r.step("system", 10, "Administrator approval granted.")
	syscall.Umask(0022)
	lock, err := os.OpenFile("/private/var/run/tungo-setup.lock", os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return failed
	}
	defer lock.Close()
	if syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		return failed
	}
	busy := func() error {
		err := exec.Command("/usr/bin/pgrep", "-x", "TunGo|tungo-backend|tungo-tunnel").Run()
		var exit *exec.ExitError
		if errors.As(err, &exit) && exit.ExitCode() == 1 {
			return nil
		}
		return errors.New("TunGo is running")
	}
	if busy() != nil {
		return running
	}
	if checkDestination(appDir, "Contents/Info.plist", "Contents/MacOS/tungo-backend") != nil {
		r.step("log", 0, "Unexpected application at the TunGo installation path.")
		return failed
	}
	if action == "remove" {
		r.step("remove", 70, "Removing TunGo and its VPN service.")
		if removeLaunchd() != nil {
			return failed
		}
		if os.RemoveAll(appDir) != nil {
			return failed
		}
		return 0
	}
	return r.stage(data, appDir, func(stage string) int {
		if os.Chmod(stage, 0755) != nil || command("/usr/bin/codesign", "--verify", "--deep", "--strict", stage) != nil {
			return 9
		}
		if busy() != nil {
			return running
		}
		return r.replace(transaction{target: appDir, stop: busy, configure: func() error {
			if extension {
				return nil
			}
			return command(filepath.Join(appDir, "Contents/MacOS/tungo-tunnel"), "--install-launchd-service", "--uid", strconv.Itoa(int(uid)))
		}, undo: func() error { return nil }}, stage)
	})
}

func removeLaunchd() error {
	const label = "io.github.jscommander.tungo.vpn"
	const plist = "/Library/LaunchDaemons/" + label + ".plist"
	const helper = "/Library/PrivilegedHelperTools/" + label
	data, err := os.ReadFile(plist)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil || !strings.Contains(string(data), "<string>"+helper+"/tungo-tunnel</string>") {
		return errors.New("unexpected launchd job")
	}
	if command("/bin/launchctl", "print", "system/"+label) == nil {
		if err := command("/bin/launchctl", "bootout", "system/"+label); err != nil {
			return err
		}
	}
	if err := os.Remove(plist); err != nil {
		return err
	}
	if err := os.Remove(helper + "/tungo-tunnel"); err != nil && !os.IsNotExist(err) {
		return err
	}
	if err := os.Remove("/private/var/run/" + label + ".sock"); err != nil && !os.IsNotExist(err) {
		return err
	}
	return os.Remove(helper)
}

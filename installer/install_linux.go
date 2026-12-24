package installer

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"

	"golang.org/x/sys/unix"
)

const (
	appDir      = "/opt/TunGo"
	linuxHelper = "/usr/local/lib/tungo/tungo-tunnel"
)

func elevated() bool { return os.Geteuid() == 0 }

func launch(action string) int {
	path, err := os.Executable()
	if err != nil {
		return failed
	}
	cmd := exec.Command("/usr/bin/pkexec", "--disable-internal-agent", path, "--worker", action, "local")
	cmd.Stdout = os.Stdout
	return exitCode(cmd.Run())
}

func worker(data []byte, extension bool, action, channel string) int {
	uid := os.Getenv("PKEXEC_UID")
	id, err := strconv.ParseUint(uid, 10, 32)
	if err != nil || id == 0 || channel != "local" || extension {
		return denied
	}
	account, err := user.LookupId(uid)
	if err != nil {
		return denied
	}
	os.Setenv("PATH", "/usr/sbin:/usr/bin:/sbin:/bin")
	// A closed UI must not interrupt a privileged file replacement.
	signal.Ignore(syscall.SIGPIPE)
	syscall.Umask(0022)
	if os.Chdir("/") != nil {
		return failed
	}
	r := report{os.Stdout}
	r.step("system", 10, "Administrator approval granted.")
	lock, err := os.OpenFile("/run/tungo-setup.lock", os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return failed
	}
	defer lock.Close()
	info, err := lock.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Sys().(*syscall.Stat_t).Uid != 0 {
		return failed
	}
	if unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB) != nil {
		return failed
	}
	// Older installers released flock between commands, leaving a PID.
	if b, err := io.ReadAll(io.LimitReader(lock, 64)); err != nil {
		return failed
	} else if pid, _ := strconv.Atoi(strings.TrimSpace(string(b))); pid > 1 && pid != os.Getpid() && syscall.Kill(pid, 0) == nil {
		return failed
	}
	if lock.Truncate(0) != nil {
		return failed
	}
	if busy() {
		return running
	}
	if !exists("/run/systemd/system") {
		return 4
	}
	if code := r.checkPaths(); code != 0 {
		return code
	}
	if exists(backupDir) {
		r.step("log", 0, "Recovering an interrupted installation.")
		if restore() != nil {
			return failed
		}
	}
	if action == "remove" {
		r.step("remove", 70, "Removing TunGo and its VPN service.")
		if !exists(appDir+"/TunGo") || !exists(appDir+"/tungo-backend") || stopService() != nil || busy() {
			return failed
		}
		for _, path := range systemFiles {
			if removeFile(path) != nil {
				return failed
			}
		}
		if systemctl("daemon-reload") != nil || os.RemoveAll(appDir) != nil {
			return failed
		}
		return 0
	}
	if code := r.dependencies(); code != 0 {
		return code
	}
	return r.stage(data, appDir, func(stage string) int { return r.installLinux(stage, account) })
}

const (
	backupDir   = appDir + ".previous"
	socketUnit  = "tungo-vpn.socket"
	serviceUnit = "tungo-vpn@.service"
	unitDir     = "/etc/systemd/system/"
	desktopDir  = "/usr/local/share/applications/"
	appID       = "io.github.jscommander.tungo"
)

var systemFiles = []string{
	linuxHelper,
	"/usr/share/polkit-1/actions/" + appID + ".policy",
	desktopDir + appID + ".desktop", desktopDir + appID + ".maintenance.desktop",
	unitDir + socketUnit, unitDir + serviceUnit,
}

func exists(path string) bool {
	_, err := os.Lstat(path)
	return !os.IsNotExist(err)
}

func removeFile(path string) error {
	err := os.Remove(path)
	if os.IsNotExist(err) {
		return nil
	}
	return err
}

func busy() bool {
	files, err := filepath.Glob("/proc/[0-9]*/comm")
	if err != nil || len(files) == 0 {
		return true
	}
	for _, file := range files {
		b, err := os.ReadFile(file)
		if err != nil {
			continue
		}
		name := strings.TrimSpace(string(b))
		for _, binary := range []string{"TunGo", "tungo-backend", "tungo-worker", "tungo-tunnel"} {
			if name == binary || strings.HasPrefix(name, binary+".t") {
				stat, err := os.ReadFile(filepath.Join(filepath.Dir(file), "stat"))
				if err == nil && !strings.Contains(string(stat), ") Z ") {
					return true
				}
			}
		}
	}
	return false
}

const (
	wrongOwner    = 14
	unsafeMode    = 15
	unmanagedUnit = 16
	wrongType     = 17
	pathFailure   = 18
)

type pathIssue struct {
	code   int
	path   string
	detail string
	owner  string
}

func (r report) logPathIssue(issue *pathIssue) int {
	_ = json.NewEncoder(r.out).Encode(event{
		Step: "log", Code: issue.code, Path: issue.path, Owner: issue.owner,
		Message: fmt.Sprintf("Cannot use %s: %s", issue.path, issue.detail),
	})
	return issue.code
}

func checkMetadata(path string, mode os.FileMode, uid uint32, directory bool) *pathIssue {
	switch {
	case mode&os.ModeSymlink != 0:
		return &pathIssue{code: wrongType, path: path, detail: "symbolic links are not allowed."}
	case directory && !mode.IsDir():
		return &pathIssue{code: wrongType, path: path, detail: "expected a directory."}
	case !directory && !mode.IsRegular():
		return &pathIssue{code: wrongType, path: path, detail: "expected a regular file."}
	case uid != 0:
		id := strconv.FormatUint(uint64(uid), 10)
		owner := "UID " + id
		if account, err := user.LookupId(id); err == nil && account.Username != "" {
			owner = account.Username
		}
		return &pathIssue{code: wrongOwner, path: path, owner: owner, detail: fmt.Sprintf("owner UID is %d; expected root (UID 0).", uid)}
	case mode.Perm()&0022 != 0:
		return &pathIssue{code: unsafeMode, path: path, detail: fmt.Sprintf("mode %04o allows group or other users to write.", mode.Perm())}
	}
	return nil
}

func protectedDirectory(path string) *pathIssue {
	if path == "/" {
		return nil
	}
	if issue := protectedDirectory(filepath.Dir(path)); issue != nil {
		return issue
	}
	info, err := os.Lstat(path)
	if err != nil {
		return &pathIssue{code: pathFailure, path: path, detail: err.Error()}
	}
	return checkMetadata(path, info.Mode(), info.Sys().(*syscall.Stat_t).Uid, true)
}

func (r report) checkPaths() int {
	code := 0
	// Report independent directory failures together, but don't create more
	// directories after a failure or inspect files below an unsafe parent.
	for _, path := range []string{"/opt", filepath.Dir(linuxHelper), filepath.Clean(desktopDir), filepath.Clean(unitDir)} {
		if !exists(path) {
			if code != 0 {
				continue
			}
			if err := os.MkdirAll(path, 0755); err != nil {
				return r.logPathIssue(&pathIssue{code: pathFailure, path: path, detail: err.Error()})
			}
		}
		if issue := protectedDirectory(path); issue != nil {
			result := r.logPathIssue(issue)
			if code == 0 {
				code = result
			}
		}
	}
	if code != 0 {
		return code
	}
	if exists(appDir) {
		if issue := protectedDirectory(appDir); issue != nil {
			return r.logPathIssue(issue)
		}
		if !exists(backupDir) && checkDestination(appDir, "TunGo", "tungo-backend") != nil {
			return r.logPathIssue(&pathIssue{code: pathFailure, path: appDir, detail: "could not verify both TunGo and tungo-backend as regular files. Refusing to replace this directory."})
		}
	}
	for _, path := range systemFiles {
		if !exists(path) {
			continue
		}
		if issue := protectedDirectory(filepath.Dir(path)); issue != nil {
			return r.logPathIssue(issue)
		}
		info, err := os.Lstat(path)
		if err != nil {
			return r.logPathIssue(&pathIssue{code: pathFailure, path: path, detail: err.Error()})
		}
		if issue := checkMetadata(path, info.Mode(), info.Sys().(*syscall.Stat_t).Uid, false); issue != nil {
			return r.logPathIssue(issue)
		}
		if strings.HasPrefix(path, unitDir) {
			if issue := checkUnit(path); issue != nil {
				return r.logPathIssue(issue)
			}
		}
	}
	return 0
}

func checkUnit(path string) *pathIssue {
	b, err := os.ReadFile(path)
	if err != nil {
		return &pathIssue{code: pathFailure, path: path, detail: err.Error()}
	}
	if !strings.HasPrefix(string(b), "# Managed by TunGo Setup.\n") {
		return &pathIssue{code: unmanagedUnit, path: path, detail: "systemd unit has no TunGo Setup marker. Refusing to modify it."}
	}
	return nil
}

func (r report) dependencies() int {
	b, err := os.ReadFile("/etc/os-release")
	if err != nil {
		return 11
	}
	var distro string
	for _, line := range strings.Split(string(b), "\n") {
		if value, ok := strings.CutPrefix(line, "ID="); ok {
			distro = strings.Trim(value, "\"'")
			break
		}
	}
	ip, iptables := "iproute2", "iptables"
	var install []string
	switch distro {
	case "ubuntu", "debian", "linuxmint", "pop":
		install = []string{"apt-get", "install", "-y", "--no-install-recommends"}
	case "fedora":
		ip, iptables = "iproute", "iptables-nft"
		install = []string{"dnf", "install", "-y"}
	case "arch", "manjaro":
		install = []string{"pacman", "-S", "--needed", "--noconfirm"}
	default:
		return 11
	}
	r.step("system", 15, "Checking Linux system dependencies.")
	var missing []string
	required := map[string]string{"ip": ip, "iptables": iptables, "setpriv": "util-linux"}
	for name, pkg := range required {
		if _, err := exec.LookPath(name); err != nil {
			missing = append(missing, pkg)
		}
	}
	if len(missing) > 0 {
		r.step("log", 0, "Installing dependencies: "+strings.Join(missing, ", ")+".")
		if install[0] == "apt-get" {
			os.Setenv("DEBIAN_FRONTEND", "noninteractive")
			if command("apt-get", "update") != nil {
				return failed
			}
		}
		if command(install[0], append(install[1:], missing...)...) != nil {
			return failed
		}
	}
	for name := range required {
		if _, err := exec.LookPath(name); err != nil {
			return failed
		}
	}
	return 0
}

func systemctl(args ...string) error { return command("/usr/bin/systemctl", args...) }

func stopService() error {
	if exists(unitDir + socketUnit) {
		if err := systemctl("disable", "--now", socketUnit); err != nil {
			return err
		}
	}
	if busy() {
		return errors.New("TunGo is running")
	}
	return nil
}

func atomicCopy(src, dest string, mode os.FileMode) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.CreateTemp(filepath.Dir(dest), ".tungo-")
	if err != nil {
		return err
	}
	defer os.Remove(out.Name())
	_, err = io.Copy(out, in)
	if err = errors.Join(err, out.Chmod(mode), out.Close()); err != nil {
		return err
	}
	return os.Rename(out.Name(), dest)
}

func mark(name string) error { return os.WriteFile(backupDir+"/"+name, nil, 0600) }

func backup() error {
	if err := os.Mkdir(backupDir, 0700); err != nil {
		return err
	}
	if err := mark("tungo-setup"); err != nil {
		return err
	}
	if err := os.Mkdir(backupDir+"/system", 0700); err != nil {
		return err
	}
	for _, path := range systemFiles {
		if !exists(path) {
			continue
		}
		info, err := os.Stat(path)
		if err != nil {
			return err
		}
		if err := atomicCopy(path, backupDir+"/system/"+filepath.Base(path), info.Mode().Perm()); err != nil {
			return err
		}
	}
	if exists(unitDir + socketUnit) {
		for op, marker := range map[string]string{"is-active": "socket-active", "is-enabled": "socket-enabled"} {
			if systemctl(op, "--quiet", socketUnit) == nil {
				if err := mark(marker); err != nil {
					return err
				}
			}
		}
	}
	if exists(appDir) {
		if err := mark("had-app"); err != nil {
			return err
		}
	}
	return mark("ready")
}

func discardBackup() error {
	if err := removeFile(backupDir + "/ready"); err != nil {
		return err
	}
	return os.RemoveAll(backupDir)
}

// Preserve the previous installer's marker format across upgrades. Never
// restore a backup that was only partially populated or already committed.
func restore() error {
	info, err := os.Lstat(backupDir)
	if err != nil || !info.IsDir() || info.Mode().Perm() != 0700 || info.Sys().(*syscall.Stat_t).Uid != 0 || !exists(backupDir+"/tungo-setup") {
		return os.ErrPermission
	}
	if !exists(backupDir + "/ready") {
		return discardBackup()
	}
	if busy() {
		return errors.New("TunGo is running")
	}
	if err := stopService(); err != nil {
		return err
	}
	if exists(backupDir+"/app") || !exists(backupDir+"/had-app") {
		if err := os.RemoveAll(appDir); err != nil {
			return err
		}
		if exists(backupDir + "/app") {
			if err := os.Rename(backupDir+"/app", appDir); err != nil {
				return err
			}
		}
	}
	for _, path := range systemFiles {
		saved := backupDir + "/system/" + filepath.Base(path)
		if info, err := os.Stat(saved); err == nil {
			if err := atomicCopy(saved, path, info.Mode().Perm()); err != nil {
				return err
			}
		} else if os.IsNotExist(err) {
			if err := removeFile(path); err != nil {
				return err
			}
		} else {
			return err
		}
	}
	if err := systemctl("daemon-reload"); err != nil {
		return err
	}
	if exists(backupDir + "/socket-enabled") {
		if err := systemctl("enable", socketUnit); err != nil {
			return err
		}
	}
	if exists(backupDir + "/socket-active") {
		if err := systemctl("start", socketUnit); err != nil {
			return err
		}
	}
	return discardBackup()
}

func (r report) installLinux(stage string, account *user.User) (code int) {
	if busy() {
		return running
	}
	if code := r.checkPaths(); code != 0 {
		return code
	}
	previous := exists(appDir)
	owner := account.Uid
	if exists(unitDir + socketUnit) {
		data, err := os.ReadFile(unitDir + socketUnit)
		if err != nil {
			return failed
		}
		for _, line := range strings.Split(string(data), "\n") {
			if v, ok := strings.CutPrefix(line, "SocketUser="); ok {
				id, err := strconv.ParseUint(v, 10, 32)
				if err != nil || id == 0 {
					return failed
				}
				owner = strconv.FormatUint(id, 10)
			}
		}
	}
	r.step("backup", 70, "Backing up the application and system files.")
	if backup() != nil {
		return failed
	}
	defer func() {
		if code == 0 {
			return
		}
		r.step("rollback", 90, "Restoring the previous installation.")
		if restore() != nil {
			code = failed
			return
		}
		if code != running {
			if previous {
				code = restored
			} else {
				code = rolledBack
			}
		}
	}()
	if stopService() != nil {
		if busy() {
			return running
		}
		return failed
	}
	if previous && os.Rename(appDir, backupDir+"/app") != nil {
		return failed
	}
	r.step("files", 74, "Installing TunGo and desktop entries.")
	if os.Mkdir(appDir, 0755) != nil {
		return failed
	}
	for _, name := range []string{"TunGo", "tungo-backend", "libtungo_tray.linux.x86_64.so", "linux_tray.gdextension", "LICENSE", "THIRD-PARTY-NOTICES.txt", "tungo.png", "TunGoMaintenance"} {
		if os.Rename(filepath.Join(stage, name), filepath.Join(appDir, name)) != nil {
			return failed
		}
	}
	for _, path := range systemFiles {
		name := filepath.Base(path)
		from := filepath.Join(stage, name)
		switch {
		case strings.HasSuffix(name, ".policy"):
			if removeFile(path) != nil {
				return failed
			}
			continue
		case strings.HasPrefix(path, unitDir):
			template, err := os.ReadFile(from + ".in")
			if err != nil || os.WriteFile(from, []byte(strings.ReplaceAll(string(template), "@UID@", owner)), 0644) != nil {
				return failed
			}
		}
		mode := os.FileMode(0644)
		if path == linuxHelper {
			mode = 0755
		}
		if atomicCopy(from, path, mode) != nil {
			return failed
		}
	}
	r.step("service", 82, "Registering the systemd VPN service.")
	if systemctl("daemon-reload") != nil || systemctl("enable", "--now", socketUnit) != nil || systemctl("is-active", "--quiet", socketUnit) != nil {
		return failed
	}
	r.step("verify", 88, "Checking installed files and service access as the installing user.")
	for _, path := range []string{appDir + "/TunGo", appDir + "/tungo-backend", appDir + "/libtungo_tray.linux.x86_64.so", appDir + "/TunGoMaintenance", linuxHelper} {
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0755 || info.Sys().(*syscall.Stat_t).Uid != 0 {
			return failed
		}
	}
	if command("setpriv", "--reuid", account.Uid, "--regid", account.Gid, "--init-groups", "--reset-env", linuxHelper, "--check-service") != nil {
		return failed
	}
	if err := discardBackup(); err != nil && exists(backupDir+"/ready") {
		return failed
	}
	return 0
}

func confirmRemoval() bool {
	fmt.Fprint(os.Stderr, "Uninstall TunGo? Profiles will be kept. [y/N] ")
	var answer string
	_, err := fmt.Scanln(&answer)
	return err == nil && strings.EqualFold(answer, "y")
}

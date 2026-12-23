//go:build darwin

package macos

import (
	"bytes"
	"context"
	"crypto/sha256"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

const (
	launchdLabel  = "io.github.jscommander.tungo.vpn"
	launchdTarget = "system/" + launchdLabel
	launchdDir    = "/Library/PrivilegedHelperTools/" + launchdLabel
	launchdHelper = launchdDir + "/tungo-tunnel"
	launchdSocket = "/private/var/run/" + launchdLabel + ".sock"
	launchdPlist  = "/Library/LaunchDaemons/" + launchdLabel + ".plist"
)

func (d Runner) checkLaunchd() error {
	if !filepath.IsAbs(d.Executable) {
		return models.NewError("installation", "the bundled macOS tunnel helper is missing")
	}
	if info, err := os.Stat(d.Executable); err != nil || !info.Mode().IsRegular() {
		return models.NewError("installation", "the bundled macOS tunnel helper is missing")
	}
	for _, path := range []string{launchdDir, launchdHelper, launchdPlist} {
		if err := trustedLaunchdPath(path, path == launchdDir); err != nil {
			return models.NewError("installation", "the installed launchd service path is unsafe")
		}
	}
	plist, err := os.ReadFile(launchdPlist)
	if err != nil {
		return models.NewError("installation", "could not read the installed launchd job")
	}
	if !bytes.Equal(plist, launchdJob(os.Getuid())) {
		return models.NewError("installation", "outdated launchd service")
	}
	bundled, err := tunnelHelperDigest(d.Executable)
	if err != nil {
		return models.NewError("installation", "could not read the bundled macOS tunnel helper")
	}
	installed, err := tunnelHelperDigest(launchdHelper)
	if err != nil {
		return models.NewError("installation", "could not read the installed macOS tunnel helper")
	}
	if bundled != installed {
		return models.NewError("installation", "outdated launchd service")
	}
	if !launchdSocketReady(os.Getuid()) || launchctl("print", launchdTarget) != nil {
		return models.NewError("installation", "launchd service unavailable")
	}
	return nil
}

func (d Runner) runLaunchd(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	if err := d.checkLaunchd(); err != nil {
		return err
	}
	dialer := net.Dialer{Timeout: 5 * time.Second}
	conn, err := dialer.DialContext(ctx, "unix", launchdSocket)
	if err != nil {
		if ctx.Err() != nil {
			return nil
		}
		return models.NewError("installation", "could not connect to the macOS launchd service")
	}
	defer conn.Close()
	if uid, err := peerUID(conn.(*net.UnixConn)); err != nil || uid != 0 {
		return models.NewError("installation", "invalid macOS tunnel service identity")
	}
	return runTunnelClient(ctx, conn, config, update)
}

func tunnelHelperDigest(path string) (digest [sha256.Size]byte, err error) {
	file, err := os.Open(path)
	if err != nil {
		return digest, err
	}
	defer file.Close()
	hash := sha256.New()
	if _, err := io.Copy(hash, file); err != nil {
		return digest, err
	}
	copy(digest[:], hash.Sum(nil))
	return digest, nil
}

func trustedLaunchdPath(path string, directory bool) error {
	info, err := os.Lstat(path)
	if err != nil {
		return err
	}
	owner, ok := info.Sys().(*syscall.Stat_t)
	if !ok || owner.Uid != 0 || info.Mode().Perm()&0022 != 0 ||
		(directory && !info.IsDir()) || (!directory && !info.Mode().IsRegular()) {
		return fmt.Errorf("unsafe TunGo service path: %s", path)
	}
	return nil
}

func launchdSocketReady(uid int) bool {
	info, err := os.Lstat(launchdSocket)
	if err != nil || info.Mode()&os.ModeSocket == 0 || info.Mode().Perm() != 0600 {
		return false
	}
	owner, ok := info.Sys().(*syscall.Stat_t)
	return ok && owner.Uid == uint32(uid)
}

func launchdJob(uid int) []byte {
	// launchd passes each accepted connection on stdin, so the exported Go
	// helper can stay CGO-free on both macOS architectures.
	return fmt.Appendf(nil, `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>%s</string>
	<key>ProgramArguments</key>
	<array>
		<string>%s</string>
		<string>--launchd-socket</string>
		<string>--uid</string><string>%d</string>
	</array>
	<key>inetdCompatibility</key>
	<dict><key>Wait</key><false/></dict>
	<key>Sockets</key>
	<dict>
		<key>VPN</key>
		<dict>
			<key>SockPathName</key><string>%s</string>
			<key>SockPathOwner</key><integer>%d</integer>
			<key>SockPathMode</key><integer>384</integer>
		</dict>
	</dict>
</dict>
</plist>
`, launchdLabel, launchdHelper, uid, launchdSocket, uid)
}

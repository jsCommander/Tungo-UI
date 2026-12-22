//go:build darwin

package macos

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"golang.org/x/sys/unix"
)

const tunnelLock = "/private/var/run/tungo-gui.lock"

// InstallLaunchdService is called only by the explicitly authorized helper.
func InstallLaunchdService(uid int) error {
	if os.Geteuid() != 0 || uid <= 0 || int(uint32(uid)) != uid {
		return errors.New("TunGo service setup requires root and an unprivileged owner")
	}
	lock, err := lockTunnel()
	if errors.Is(err, unix.EWOULDBLOCK) {
		return errors.New("TunGo tunnel is busy")
	}
	if err != nil {
		return err
	}
	defer lock.Close()
	for _, directory := range []string{filepath.Dir(launchdDir), launchdDir, filepath.Dir(launchdPlist)} {
		if err := os.Mkdir(directory, 0755); err != nil && !errors.Is(err, os.ErrExist) {
			return err
		}
		if err := trustedLaunchdPath(directory, true); err != nil {
			return err
		}
	}

	executable, err := os.Executable()
	if err != nil {
		return err
	}
	if err := trustedLaunchdPath(executable, false); err != nil {
		return err
	}
	nextHelper, err := os.ReadFile(executable)
	if err != nil {
		return err
	}
	previousHelper, err := readInstalledServiceFile(launchdHelper)
	if err != nil {
		return err
	}
	previousPlist, err := readInstalledServiceFile(launchdPlist)
	if err != nil {
		return err
	}
	loaded := launchctl("print", launchdTarget) == nil
	if (loaded && previousPlist == nil) || (previousPlist != nil &&
		!bytes.Contains(previousPlist, []byte("<string>"+launchdHelper+"</string>"))) {
		return errors.New("unexpected launchd job under the TunGo service label")
	}
	if loaded {
		if err := launchctl("bootout", launchdTarget); err != nil {
			return err
		}
	}

	if err := replaceLaunchdService(nextHelper, launchdJob(uid), true); err != nil || !launchdSocketReady(uid) {
		if err == nil {
			err = errors.New("launchd did not create the TunGo socket")
		}
		if launchctl("print", launchdTarget) == nil {
			if stopErr := launchctl("bootout", launchdTarget); stopErr != nil {
				return errors.Join(err, stopErr)
			}
		}
		return errors.Join(err, replaceLaunchdService(previousHelper, previousPlist, loaded))
	}
	return nil
}

func lockTunnel() (*os.File, error) {
	fd, err := unix.Open(tunnelLock, unix.O_CREAT|unix.O_RDWR|unix.O_NOFOLLOW|unix.O_CLOEXEC|unix.O_NONBLOCK, 0600)
	if err != nil {
		return nil, err
	}
	file := os.NewFile(uintptr(fd), tunnelLock)
	var info unix.Stat_t
	if err = unix.Fstat(fd, &info); err == nil {
		if info.Uid != 0 || info.Mode&unix.S_IFMT != unix.S_IFREG || info.Mode&0022 != 0 {
			err = errors.New("unsafe TunGo tunnel lock")
		} else {
			err = unix.Flock(fd, unix.LOCK_EX|unix.LOCK_NB)
		}
	}
	if err != nil {
		file.Close()
		return nil, err
	}
	return file, nil
}

func readInstalledServiceFile(path string) ([]byte, error) {
	if err := trustedLaunchdPath(path, false); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil, nil
		}
		return nil, err
	}
	return os.ReadFile(path)
}

func launchctl(arguments ...string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := exec.CommandContext(ctx, "/bin/launchctl", arguments...).Run(); err != nil {
		return fmt.Errorf("launchctl %s: %w", arguments[0], err)
	}
	return nil
}

func replaceLaunchdService(helper, plist []byte, load bool) error {
	if err := removeServiceSocket(launchdSocket); err != nil {
		return err
	}
	if err := writeServiceFile(launchdHelper, helper, 0755); err != nil {
		return err
	}
	if err := writeServiceFile(launchdPlist, plist, 0644); err != nil {
		return err
	}
	if load {
		return launchctl("bootstrap", "system", launchdPlist)
	}
	return nil
}

// Bootout can leave the old socket inode in place. Remove it only after
// stopping the job, and never follow or replace another kind of file.
func removeServiceSocket(path string) error {
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if info.Mode()&os.ModeSocket == 0 {
		return errors.New("unexpected file at the TunGo service socket path")
	}
	return os.Remove(path)
}

func writeServiceFile(path string, contents []byte, mode os.FileMode) error {
	if contents == nil {
		err := os.Remove(path)
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	file, err := os.CreateTemp(filepath.Dir(path), ".tungo-")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, writeErr := file.Write(contents)
	modeErr := file.Chmod(mode)
	if err := errors.Join(writeErr, modeErr, file.Close()); err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}

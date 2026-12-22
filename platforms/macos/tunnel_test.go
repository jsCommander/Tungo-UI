//go:build darwin

package macos

import (
	"net"
	"os"
	"path/filepath"
	"testing"
)

func TestUnixPeerUsesKernelCredentials(t *testing.T) {
	path := filepath.Join(t.TempDir(), "s")
	listener, err := net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	done := make(chan error, 1)
	go func() {
		conn, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: path, Net: "unix"})
		if err == nil {
			defer conn.Close()
			var uid uint32
			uid, err = peerUID(conn)
			if uid != uint32(os.Getuid()) {
				t.Errorf("unexpected peer uid %d", uid)
			}
		}
		done <- err
	}()
	conn, err := listener.AcceptUnix()
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	uid, err := peerUID(conn)
	if err != nil || uid != uint32(os.Getuid()) {
		t.Fatal("kernel credentials not verified", uid, err)
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}

func TestTunnelProcessRefusesUnprivilegedInvocation(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("test requires normal user")
	}
	if err := RunTunnelProcess("/nonexistent", os.Getuid()); err == nil {
		t.Fatal("unprivileged tunnel process accepted")
	}
	if err := RunLaunchdTunnel(os.Getuid()); err == nil {
		t.Fatal("unprivileged launchd tunnel process accepted")
	}
	if err := InstallLaunchdService(os.Getuid()); err == nil {
		t.Fatal("unprivileged launchd setup accepted")
	}
}

func TestShellQuoteDoesNotInterpolateBundlePath(t *testing.T) {
	if got := shellQuote("/a b/o'c;$(echo bad)"); got != "'/a b/o'\"'\"'c;$(echo bad)'" {
		t.Fatalf("unsafe quoting: %q", got)
	}
}

func TestStaleServiceSocket(t *testing.T) {
	path := filepath.Join(t.TempDir(), "s")
	listener, err := net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		t.Fatal(err)
	}
	listener.SetUnlinkOnClose(false)
	if err := listener.Close(); err != nil {
		t.Fatal(err)
	}
	if err := removeServiceSocket(path); err != nil {
		t.Fatal(err)
	}
	listener, err = net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		t.Fatal(err)
	}
	if err := listener.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("unrelated fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := removeServiceSocket(path); err == nil {
		t.Fatal("non-socket path was accepted")
	}
	if contents, err := os.ReadFile(path); err != nil || string(contents) != "unrelated fixture" {
		t.Fatalf("unrelated file was changed: %q, %v", contents, err)
	}
}

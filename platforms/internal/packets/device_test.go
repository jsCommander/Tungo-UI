//go:build android || darwin

package packets

import (
	"errors"
	"os"
	"testing"

	"golang.org/x/sys/unix"
)

func TestTryReadDrainsOnlyQueuedPackets(t *testing.T) {
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(fds[1])
	if err := unix.SetNonblock(fds[0], true); err != nil {
		unix.Close(fds[0])
		t.Fatal(err)
	}
	file := os.NewFile(uintptr(fds[0]), "packet-test")
	defer file.Close()
	d, err := New(file)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := unix.Write(fds[1], []byte("packet")); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 32)
	if n, err := d.TryRead(buf); err != nil || string(buf[:n]) != "packet" {
		t.Fatalf("queued packet: n=%d err=%v", n, err)
	}
	if n, err := d.TryRead(buf); n != 0 || !errors.Is(err, unix.EAGAIN) {
		t.Fatalf("empty queue: n=%d err=%v", n, err)
	}
}

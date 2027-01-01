//go:build android || darwin

// Package packets adapts nonblocking platform packet descriptors to the VPN library.
package packets

import (
	"io"
	"syscall"

	"golang.org/x/sys/unix"
)

type Device struct {
	io.ReadWriteCloser
	raw syscall.RawConn
}

func New(stream io.ReadWriteCloser) (*Device, error) {
	conn, ok := stream.(syscall.Conn)
	if !ok {
		return nil, unix.ENOTSUP
	}
	raw, err := conn.SyscallConn()
	if err != nil {
		return nil, err
	}
	return &Device{stream, raw}, nil
}

// TryRead drains queued packets for a UDP batch. Returning true even on
// EAGAIN avoids waiting in the Go poller while the batch needs flushing.
func (d *Device) TryRead(p []byte) (int, error) {
	var n int
	var readErr error
	err := d.raw.Read(func(fd uintptr) bool {
		n, readErr = unix.Read(int(fd), p)
		return true
	})
	if err != nil {
		return 0, err
	}
	if readErr != nil {
		return 0, readErr
	}
	return n, nil
}

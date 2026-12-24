//go:build windows || darwin

package installer

import (
	"crypto/rand"
	"encoding/hex"
	"io"
	"net"
	"os"
	"time"
)

func channelID() string {
	var id [16]byte
	_, _ = rand.Read(id[:])
	return hex.EncodeToString(id[:])
}

func validID(id string) bool {
	_, err := hex.DecodeString(id)
	return len(id) == 32 && err == nil
}

// UAC and AppleScript don't preserve the caller's stdout. Relay the worker's
// one-way local stream to Godot, and get the exit code independently.
func relay(listener net.Listener, trusted func(net.Conn) bool, run func() int) int {
	done := make(chan error, 1)
	go func() {
		c, err := listener.Accept()
		if err == nil {
			defer c.Close()
			if !trusted(c) {
				done <- os.ErrPermission
				return
			}
			_, err = io.Copy(os.Stdout, c)
		}
		done <- err
	}()
	code := run()
	listener.Close()
	select {
	case err := <-done:
		if err != nil && code == 0 {
			return failed
		}
	case <-time.After(3 * time.Second):
		return failed
	}
	return code
}

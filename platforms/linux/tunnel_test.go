//go:build linux && !android

package linux

import (
	"errors"
	"net"
	"os"
	"strings"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

func TestTunnelEventLoss(t *testing.T) {
	for _, tc := range []struct{ name, message, reason string }{
		{"closed", "", "EOF"},
		{"truncated", `{"log":{"message":"private`, "unexpected EOF"},
		{"malformed", `{"private":!}`, "invalid JSON"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM, 0)
			if err != nil {
				t.Fatal(err)
			}
			client := os.NewFile(uintptr(fds[0]), "client")
			defer client.Close()
			peer := os.NewFile(uintptr(fds[1]), "peer")
			defer peer.Close()
			conn, err := net.FileConn(client)
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			if err := conn.SetReadDeadline(time.Now().Add(time.Second)); err != nil {
				t.Fatal(err)
			}
			if _, err := peer.WriteString(tc.message); err != nil {
				t.Fatal(err)
			}
			if err := unix.Shutdown(fds[1], unix.SHUT_WR); err != nil {
				t.Fatal(err)
			}
			err = runConnection(t.Context(), conn.(*net.UnixConn), vpn.Configuration{}, nil)
			var failure *models.AppError
			if !errors.As(err, &failure) || failure.Code != "helper_lost" ||
				!strings.Contains(failure.Message, tc.reason) || strings.Contains(failure.Message, "private") {
				t.Fatalf("unexpected tunnel diagnostic: %v", err)
			}
		})
	}
}

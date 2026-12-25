//go:build darwin || (linux && !android) || windows

package vpnconnection

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"syscall"
	"testing"
)

func TestLostHelperDiagnostic(t *testing.T) {
	for _, tc := range []struct {
		err  error
		want string
	}{
		{io.EOF, "EOF"},
		{io.ErrUnexpectedEOF, "unexpected EOF"},
		{&net.OpError{Op: "read", Err: os.ErrDeadlineExceeded}, "timeout"},
		{syscall.ECONNRESET, "connection reset"},
		{&json.SyntaxError{Offset: 12}, "invalid JSON at byte 12"},
		{&json.UnmarshalTypeError{Value: "private", Offset: 9}, "invalid event type at byte 9"},
	} {
		e := LostHelper(fmt.Errorf("private: %w", tc.err))
		if e.Code != "helper_lost" || !strings.Contains(e.Message, tc.want) || strings.Contains(e.Message, "private") {
			t.Fatalf("unexpected diagnostic: %v", e)
		}
	}
}

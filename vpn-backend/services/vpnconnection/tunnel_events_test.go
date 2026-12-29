//go:build darwin || (linux && !android) || windows

package vpnconnection

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"reflect"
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
		{syscall.ECONNRESET, syscall.ECONNRESET.Error()},
		{&json.SyntaxError{Offset: 12}, "invalid JSON at byte 12"},
		{&json.UnmarshalTypeError{Value: "number", Type: reflect.TypeOf(""), Offset: 9}, "invalid event type at byte 9"},
	} {
		err := fmt.Errorf("decode event: %w", tc.err)
		e := LostHelper(err)
		if e.Code != "helper_lost" || !strings.Contains(e.Message, tc.want) || !strings.Contains(e.Message, err.Error()) || !strings.Contains(e.Message, "tunnel_events.go:") {
			t.Fatalf("unexpected diagnostic: %v", e)
		}
	}
}

package connection

import (
	"context"
	"errors"
	"testing"
	"time"

	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/savedconfigs"
	"tungo/vpn"
)

func TestRunTunnelReturnsPlatformFailureWithoutWaitingForServerTimeout(t *testing.T) {
	configuration, err := savedconfigs.Decode(fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	for _, code := range []string{"permission", "tun_configuration", "tun_setup"} {
		t.Run(code, func(t *testing.T) {
			expected := failure.New(code, "Безопасная ошибка Android")
			ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
			defer cancel()
			var attempts int
			err := RunTunnel(ctx, configuration, func(Snapshot) {}, vpn.Options{TunFactory: func(*vpn.Configuration) (vpn.TunManager, error) {
				attempts++
				return nil, errors.Join(vpn.ErrTunSetupFailed, expected)
			}})
			var got *failure.Error
			if !errors.As(err, &got) || got.Code != expected.Code || got.Message != expected.Message {
				t.Fatalf("platform failure was replaced: got %v, want %v", err, expected)
			}
			if attempts != 1 || ctx.Err() != nil {
				t.Fatalf("platform failure was retried: attempts=%d, context=%v", attempts, ctx.Err())
			}
		})
	}
}

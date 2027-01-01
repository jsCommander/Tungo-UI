package vpnconnection

import (
	"context"
	"errors"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/profiles"
	"tungo/vpn"
)

func TestRunTunnelReturnsPlatformFailureWithoutWaitingForServerTimeout(t *testing.T) {
	configuration, err := profiles.Decode(fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	for _, code := range []string{"permission", "tun_configuration", "tun_setup"} {
		t.Run(code, func(t *testing.T) {
			expected := models.NewError(code, "Безопасная ошибка Android")
			ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
			defer cancel()
			var attempts int
			err := RunTunnel(ctx, configuration, func(models.VPNConnectionSnapshot) {}, vpn.Options{TunFactory: func(*vpn.Configuration) (vpn.TunManager, error) {
				attempts++
				return nil, errors.Join(vpn.ErrTunSetupFailed, expected)
			}})
			var got *models.AppError
			if !errors.As(err, &got) || got.Code != expected.Code || got.Message != expected.Message {
				t.Fatalf("platform failure was replaced: got %v, want %v", err, expected)
			}
			if attempts != 1 || ctx.Err() != nil {
				t.Fatalf("platform failure was retried: attempts=%d, context=%v", attempts, ctx.Err())
			}
		})
	}
}

func TestRunTunnelCoreRetriesTransientFailureAndReturnsTerminalFailure(t *testing.T) {
	config, err := profiles.Decode(fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	attempts := 0
	err = RunTunnel(ctx, config, func(models.VPNConnectionSnapshot) {}, vpn.Options{
		TunFactory: func(*vpn.Configuration) (vpn.TunManager, error) {
			attempts++
			if attempts == 1 {
				return nil, errors.New("temporary platform failure")
			}
			return nil, errors.Join(vpn.ErrTunSetupFailed, models.NewError("permission", "Permission revoked"))
		},
	})
	var failure *models.AppError
	if attempts != 2 || !errors.As(err, &failure) || failure.Code != "permission" {
		t.Fatalf("attempts=%d err=%v", attempts, err)
	}
}

func TestRunTunnelReportsInvalidConfiguration(t *testing.T) {
	err := RunTunnel(t.Context(), vpn.Configuration{}, func(models.VPNConnectionSnapshot) {}, vpn.Options{})
	var failure *models.AppError
	if !errors.As(err, &failure) || failure.Code != "configuration" {
		t.Fatalf("expected a user-facing configuration error, got %v", err)
	}
}

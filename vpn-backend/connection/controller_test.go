package connection

import (
	"context"
	"crypto/ecdh"
	"encoding/base64"
	"testing"
	"time"

	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/savedconfigs"
	clientconfig "tungo/vpn"
)

func fixtureJSON(t *testing.T) []byte {
	t.Helper()
	private := make([]byte, 32)
	private[0] = 7
	key, err := ecdh.X25519().NewPrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	public := base64.StdEncoding.EncodeToString(key.PublicKey().Bytes())
	data := `{"ClientID":1,"Protocol":"wss","ClientPrivateKey":"` + base64.StdEncoding.EncodeToString(private) + `","ClientPublicKey":"` + public + `","X25519PublicKey":"` + public + `","WSSettings":{"TunName":"tun0","Server":{"Domain":"example.invalid"},"Port":443,"IPv4Subnet":"10.42.0.0/24","DialTimeout":"5s"}}`
	return []byte(data)
}

type fixtureSession struct {
	started chan struct{}
	cleanup chan struct{}
	failure error
}

type sessionFunc func(context.Context, clientconfig.Configuration, func(Snapshot)) error

func (f sessionFunc) Run(ctx context.Context, configuration clientconfig.Configuration, update func(Snapshot)) error {
	return f(ctx, configuration, update)
}

func TestJournalIdentifiesSessionAndSeparatesRequestsFromConfirmedResults(t *testing.T) {
	store, err := savedconfigs.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	profile, err := store.Import("Journal fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	started, cleanup := make(chan struct{}), make(chan struct{})
	session := sessionFunc(func(ctx context.Context, _ clientconfig.Configuration, update func(Snapshot)) error {
		update(Snapshot{State: "connected"})
		update(Snapshot{State: "connected", Stats: Stats{RXBytes: 42}})
		close(started)
		<-ctx.Done()
		<-cleanup
		return nil
	})
	service := NewController(store, session, func() {})
	defer service.Close()
	if err := service.Connect(profile.ID); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-time.After(time.Second):
		close(cleanup)
		t.Fatal("session did not start")
	}
	view := service.View()
	if len(view.Logs) != 3 || len(service.View().Logs) != 3 {
		close(cleanup)
		t.Fatal("statistics or reading the view duplicated connection logs")
	}
	for _, entry := range view.Logs[1:] {
		if entry.ProfileName != profile.Name || entry.SessionID != view.Snapshot.SessionID || entry.SessionID == "" {
			close(cleanup)
			t.Fatal("journal entry is not associated with its profile and session")
		}
		if _, err := time.Parse(time.RFC3339Nano, entry.Time); err != nil {
			close(cleanup)
			t.Fatal("journal timestamps must include the date")
		}
	}
	service.Disconnect()
	service.Disconnect()
	view = service.View()
	if len(view.Logs) != 4 || view.Snapshot.State != "disconnecting" {
		close(cleanup)
		t.Fatal("a repeated stop should not duplicate the pending-cleanup entry")
	}
	close(cleanup)
	service.Close()
	view = service.View()
	if len(view.Logs) != 5 || view.Snapshot.State != "disconnected" || view.Logs[4].SessionID != view.Logs[1].SessionID {
		t.Fatal("confirmed cleanup must finish the same session's journal")
	}
}

func (f fixtureSession) Run(ctx context.Context, _ clientconfig.Configuration, update func(Snapshot)) error {
	close(f.started)
	update(Snapshot{State: "connected", Addresses: []string{"10.42.0.2"}, Stats: Stats{RXBytes: 42}})
	<-ctx.Done()
	<-f.cleanup
	return f.failure
}

func TestSessionCancellationWaitsForCleanup(t *testing.T) {
	store, err := savedconfigs.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	info, err := store.Import("Fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	fake := fixtureSession{make(chan struct{}), make(chan struct{}), nil}
	s := NewController(store, fake, func() {})
	if err := s.Connect(info.ID); err != nil {
		t.Fatal(err)
	}
	select {
	case <-fake.started:
	case <-time.After(time.Second):
		t.Fatal("session did not start")
	}
	if err := s.Connect(info.ID); err == nil {
		t.Fatal("duplicate session accepted")
	}
	if err := s.Delete(info.ID); err == nil {
		t.Fatal("active profile deleted")
	}
	s.Disconnect()
	if s.View().Snapshot.State != "disconnecting" {
		t.Fatal("disconnect did not enter pending state")
	}
	closed := make(chan struct{})
	go func() { s.Close(); close(closed) }()
	select {
	case <-closed:
		t.Fatal("shutdown skipped cleanup")
	case <-time.After(10 * time.Millisecond):
	}
	close(fake.cleanup)
	select {
	case <-closed:
	case <-time.After(time.Second):
		t.Fatal("cleanup did not complete")
	}
	if snapshot := s.View().Snapshot; snapshot.State != "disconnected" || snapshot.Error != nil {
		t.Fatalf("wrong final snapshot: %+v", snapshot)
	}
}

func TestCleanupFailureIsNotReportedAsSuccessfulDisconnect(t *testing.T) {
	store, err := savedconfigs.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	info, err := store.Import("Fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	fake := fixtureSession{make(chan struct{}), make(chan struct{}), failure.New("cleanup", "Не удалось восстановить DNS")}
	s := NewController(store, fake, func() {})
	if err := s.Connect(info.ID); err != nil {
		t.Fatal(err)
	}
	<-fake.started
	close(fake.cleanup)
	s.Close()
	if snapshot := s.View().Snapshot; snapshot.State != "error" || snapshot.Error == nil || snapshot.Error.Code != "cleanup" {
		t.Fatal("cleanup error hidden")
	}
	if err := s.Connect(info.ID); err == nil {
		t.Fatal("a new session must not start after unconfirmed cleanup")
	}
}

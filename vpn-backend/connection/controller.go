package connection

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"sync"

	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/journal"
	"tungo-app/vpn-backend/routing"
	"tungo-app/vpn-backend/savedconfigs"
	clientconfig "tungo/vpn"
)

// TunnelRunner hosts the VPN locally or in a privileged desktop process.
// Run must finish network cleanup before returning.
type TunnelRunner interface {
	Run(context.Context, clientconfig.Configuration, func(Snapshot)) error
}

// sessionLifecycle keeps the platform service alive across routing restarts.
type sessionLifecycle interface{ SetActive(bool) }

// sessionStateObserver receives authoritative state transitions, independently
// of attached UIs. Callbacks run under the controller lock and must not block or
// call back into Controller.
type sessionStateObserver interface{ SetState(string) }

type Controller struct {
	mu             sync.Mutex
	store          *savedconfigs.Store
	routes         *routing.Store
	session        TunnelRunner
	snapshot       Snapshot
	journal        journal.Buffer
	cancel         context.CancelFunc
	done           chan struct{}
	changed        func()
	routingSession routing.Settings
	routingApplied uint64
	routingRestart string
}

func NewController(store *savedconfigs.Store, session TunnelRunner, changed func()) *Controller {
	c := &Controller{
		store: store, routes: routing.Open(store.Directory()), session: session,
		snapshot: Snapshot{State: "disconnected", Addresses: []string{}}, changed: changed,
	}
	c.journal.Append(journal.NewEntry("info", "TunGo готов к работе"))
	return c
}

func (s *Controller) View() View {
	s.mu.Lock()
	defer s.mu.Unlock()
	return View{Version: Version, Profiles: s.store.List(), Snapshot: s.snapshot, Logs: s.journal.Entries(), Routing: s.routingView()}
}

func (s *Controller) ImportProfile(name string, raw []byte) (savedconfigs.Info, error) {
	s.mu.Lock()
	profile, err := s.store.Import(name, raw)
	if err == nil {
		s.logProfile("info", "Профиль добавлен", profile.ID, "")
	}
	s.mu.Unlock()
	s.changed()
	return profile, err
}

func (s *Controller) Delete(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.cancel != nil && s.snapshot.ProfileID == id {
		return failure.New("busy", "Сначала отключите этот профиль.")
	}
	name := s.profileName(id)
	if err := s.store.Delete(id); err != nil {
		return err
	}
	entry := journal.NewEntry("info", "Профиль удалён")
	entry.ProfileName = name
	s.journal.Append(entry)
	return nil
}

func (s *Controller) Connect(id string) error {
	s.mu.Lock()
	err := s.connectLocked(id)
	s.mu.Unlock()
	s.changed()
	return err
}

func (s *Controller) connectLocked(id string) error {
	if s.cancel != nil {
		return failure.New("busy", "Подключение уже запущено.")
	}
	if previous := s.snapshot.Error; previous != nil && (previous.Code == "cleanup" || previous.Code == "cleanup_timeout" || previous.Code == "helper_lost") {
		return failure.New("cleanup_required", "Предыдущий сеанс не подтвердил очистку. Проверьте сеть перед новым подключением.")
	}
	config, err := s.store.Configuration(id)
	if err != nil {
		return err
	}
	if err := s.routes.Failure(); s.routingSupported() && err != nil {
		return err
	}
	sessionID, err := randomSessionID()
	if err != nil {
		return failure.New("internal", "Не удалось начать сессию.")
	}
	ctx, cancel := context.WithCancel(context.Background())
	selection := s.routes.Settings()
	ctx = context.WithValue(ctx, routingContextKey{}, selection)
	s.routingSession, s.routingApplied = selection, 0
	ctx = journal.WithSessionLogs(ctx, func(entry journal.Entry) {
		s.mu.Lock()
		entry.ProfileName, entry.SessionID = s.profileName(id), sessionID
		s.journal.Append(entry)
		s.mu.Unlock()
		s.changed()
	})
	s.cancel, s.done = cancel, make(chan struct{})
	done := s.done
	s.setSnapshot(Snapshot{State: "connecting", ProfileID: id, SessionID: sessionID, Addresses: []string{}})
	s.logProfile("info", "Запрошено подключение. Ожидаем подтверждения сетевого процесса", id, sessionID)
	if platform, ok := s.session.(sessionLifecycle); ok {
		platform.SetActive(true)
	}
	go func() {
		err := s.session.Run(ctx, config, func(snapshot Snapshot) {
			s.mu.Lock()
			if ctx.Err() == nil {
				if snapshot.State == "connected" && s.routingSupported() {
					s.routingApplied = selection.Revision
				}
				snapshot.ProfileID, snapshot.SessionID = id, sessionID
				if snapshot.State != s.snapshot.State {
					s.logProfile("info", stateMessage(snapshot.State), id, sessionID)
				}
				s.setSnapshot(snapshot)
			}
			s.mu.Unlock()
			s.changed()
		})
		s.mu.Lock()
		snapshot := s.snapshot
		snapshot.State = "disconnected"
		snapshot.ProfileID = ""
		snapshot.Addresses = []string{}
		snapshot.Stats.RXRate, snapshot.Stats.TXRate = 0, 0
		if err != nil {
			var safe *failure.Error
			if !errors.As(err, &safe) {
				safe = failure.New("connection", "Не удалось запустить VPN. Проверьте подключение и повторите попытку.")
			}
			snapshot.State, snapshot.Error = "error", safe
			s.logProfile("error", safe.Message, id, sessionID)
		} else {
			snapshot.Error = nil
			s.logProfile("info", "VPN отключён. Сетевые ресурсы освобождены", id, sessionID)
		}
		s.setSnapshot(snapshot)
		s.cancel = nil
		s.routingApplied, s.routingSession = 0, routing.Settings{}
		restart := s.routingRestart
		s.routingRestart = ""
		// Cleanup and the replacement's creation share the same lock. A user
		// Disconnect/Close can cancel the intent, never race a later resurrection.
		if restart != "" && err == nil {
			if restartErr := s.connectLocked(restart); restartErr != nil {
				var safe *failure.Error
				if !errors.As(restartErr, &safe) {
					safe = failure.New("connection", "Не удалось автоматически переподключить VPN.")
				}
				snapshot := s.snapshot
				snapshot.State, snapshot.Error = "error", safe
				s.setSnapshot(snapshot)
				s.logProfile("error", safe.Message, restart, sessionID)
			}
		}
		if s.cancel == nil {
			if platform, ok := s.session.(sessionLifecycle); ok {
				platform.SetActive(false)
			}
		}
		close(done)
		s.mu.Unlock()
		s.changed()
	}()
	return nil
}

func (s *Controller) Disconnect() {
	s.mu.Lock()
	s.routingRestart = ""
	if s.cancel != nil && s.snapshot.State != "disconnecting" {
		s.logProfile("info", "Запрошено отключение. Ожидаем очистки сети", s.snapshot.ProfileID, s.snapshot.SessionID)
		s.setState("disconnecting")
		s.cancel()
	}
	s.mu.Unlock()
	s.changed()
}

func (s *Controller) Close() {
	s.Disconnect()
	s.mu.Lock()
	done := s.done
	s.mu.Unlock()
	if done != nil {
		<-done
	}
}

func (s *Controller) ClearLogs() {
	s.mu.Lock()
	s.journal.Clear()
	s.mu.Unlock()
}

func (s *Controller) setSnapshot(snapshot Snapshot) {
	previous := s.snapshot.State
	s.snapshot = snapshot
	if previous != snapshot.State {
		if platform, ok := s.session.(sessionStateObserver); ok {
			platform.SetState(snapshot.State)
		}
	}
}

func (s *Controller) setState(state string) {
	snapshot := s.snapshot
	snapshot.State = state
	s.setSnapshot(snapshot)
}

func (s *Controller) profileName(id string) string {
	for _, profile := range s.store.List() {
		if profile.ID == id {
			return profile.Name
		}
	}
	return ""
}

func (s *Controller) logProfile(level, message, profileID, sessionID string) {
	entry := journal.NewEntry(level, message)
	entry.ProfileName, entry.SessionID = s.profileName(profileID), sessionID
	s.journal.Append(entry)
}

func stateMessage(state string) string {
	switch state {
	case "connected":
		return "VPN подключён"
	case "reconnecting":
		return "Связь потеряна. Восстановление подключения…"
	default:
		return "Подключение…"
	}
}

func randomSessionID() (string, error) {
	var data [16]byte
	if _, err := rand.Read(data[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(data[:]), nil
}

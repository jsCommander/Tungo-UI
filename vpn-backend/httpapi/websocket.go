package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"reflect"
	"sync"
	"time"

	ws "github.com/coder/websocket"
	"tungo-app/vpn-backend/models"
)

type Snapshot struct {
	InstanceID string         `json:"instance_id"`
	Revision   uint64         `json:"revision"`
	View       models.AppView `json:"view"`
}

type update struct {
	InstanceID      string                     `json:"instance_id"`
	Revision        uint64                     `json:"revision"`
	View            *models.AppView            `json:"view,omitempty"`
	Stats           *models.VPNConnectionStats `json:"stats,omitempty"`
	JournalRevision uint64                     `json:"journal_revision"`
}

type eventStream struct {
	mu            sync.Mutex
	current       Snapshot
	viewID        uint64
	fullRevision  uint64
	lastPublished time.Time
	subscribers   map[chan struct{}]struct{}
}

func newEventStream(instanceID string, initial models.AppView) *eventStream {
	return &eventStream{
		current: Snapshot{instanceID, 1, initial}, fullRevision: 1,
		subscribers: make(map[chan struct{}]struct{}),
	}
}

func (s *eventStream) publish(id uint64, next models.AppView) Snapshot {
	s.mu.Lock()
	defer s.mu.Unlock()
	// A slower earlier read must not roll back an already published view.
	if id <= s.viewID {
		return s.current
	}
	s.viewID = id
	previous := s.current.View
	if reflect.DeepEqual(previous, next) {
		return s.current
	}
	statsChanged := previous.Snapshot.Stats != next.Snapshot.Stats
	journalChanged := previous.JournalRevision != next.JournalRevision
	previous.Snapshot.Stats = next.Snapshot.Stats
	previous.JournalRevision = next.JournalRevision
	fullChanged := !reflect.DeepEqual(previous, next)
	if !fullChanged && !journalChanged && time.Since(s.lastPublished) < time.Second {
		return s.current
	}
	if statsChanged {
		s.lastPublished = time.Now()
	}
	s.current.Revision++
	s.current.View = next
	if fullChanged {
		s.fullRevision = s.current.Revision
	}
	for wake := range s.subscribers {
		select {
		case wake <- struct{}{}:
		default:
		}
	}
	return s.current
}

// ServeHTTP runs behind the local server's authentication and shutdown context.
func (s *eventStream) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	wake := make(chan struct{}, 1)
	s.mu.Lock()
	if len(s.subscribers) >= 64 {
		s.mu.Unlock()
		writeError(w, http.StatusServiceUnavailable, "busy")
		return
	}
	s.subscribers[wake] = struct{}{}
	wake <- struct{}{}
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.subscribers, wake)
		s.mu.Unlock()
	}()

	conn, err := ws.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer conn.CloseNow()
	ctx := conn.CloseRead(r.Context())
	var sent uint64
	for {
		select {
		case <-ctx.Done():
			return
		case <-wake:
		}
		s.mu.Lock()
		current, fullRevision := s.current, s.fullRevision
		s.mu.Unlock()
		if current.Revision == sent {
			continue
		}
		message := update{
			InstanceID: current.InstanceID, Revision: current.Revision,
			JournalRevision: current.View.JournalRevision,
		}
		if fullRevision > sent {
			message.View = &current.View
		} else {
			message.Stats = &current.View.Snapshot.Stats
		}
		data, err := json.Marshal(message)
		if err != nil {
			return
		}
		writeCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
		err = conn.Write(writeCtx, ws.MessageText, data)
		cancel()
		if err != nil {
			return
		}
		sent = current.Revision
	}
}

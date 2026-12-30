// Package httpapi serves TunGo's authenticated local HTTP API and event stream.
package httpapi

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"net"
	"net/http"
	"sync"
	"sync/atomic"
	"time"

	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/updates"
	"tungo-app/vpn-backend/utils"
)

type Server struct {
	app     *Application
	events  *eventStream
	token   string
	ctx     context.Context
	cancel  context.CancelFunc
	updates *updates.Service

	mu        sync.Mutex
	http      *http.Server
	viewID    atomic.Uint64
	closeOnce sync.Once
	requestID atomic.Uint64
}

// ConfigureUpdates is called before the local server starts serving requests.
func (s *Server) ConfigureUpdates(root string, enabled bool) {
	s.updates = updates.New(root, enabled, func(message string) {
		entry := journal.NewEntry("warn", message)
		entry.Component = "UPDATE"
		s.app.journal.Append(entry)
		s.app.notify()
	})
}

func New(app *Application) (*Server, error) {
	var random [48]byte
	if _, err := rand.Read(random[:]); err != nil {
		return nil, err
	}
	view, err := app.View()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &Server{
		app: app, events: newEventStream(hex.EncodeToString(random[:16]), view),
		token: hex.EncodeToString(random[16:]), ctx: ctx, cancel: cancel,
	}, nil
}

func (s *Server) InstanceLockInfo(listener net.Listener) utils.TungoInstanceLockInfo {
	return utils.TungoInstanceLockInfo{Endpoint: "http://" + listener.Addr().String(), Token: s.token}
}

func (s *Server) publish() (Snapshot, error) {
	id := s.viewID.Add(1)
	view, err := s.app.View()
	if err != nil {
		return Snapshot{}, err
	}
	return s.events.publish(id, view), nil
}

func (s *Server) Serve(ctx context.Context, listener net.Listener) error {
	address, ok := listener.Addr().(*net.TCPAddr)
	if !ok || !address.IP.Equal(net.IPv4(127, 0, 0, 1)) {
		return errors.New("VPN control requires a 127.0.0.1 TCP listener")
	}
	routes := s.routes()
	server := &http.Server{
		BaseContext:       func(net.Listener) context.Context { return s.ctx },
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      45 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    8192,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Cache-Control", "no-store")
			if r.Host != address.String() || len(r.Header.Values("Origin")) != 0 ||
				subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+s.token)) != 1 {
				writeError(w, http.StatusForbidden, "forbidden")
				return
			}
			s.serveRoute(routes, w, r)
		}),
	}
	s.mu.Lock()
	if s.ctx.Err() != nil {
		s.mu.Unlock()
		return listener.Close()
	}
	s.http = server
	s.mu.Unlock()

	go func() {
		select {
		case <-ctx.Done():
			s.Close()
		case <-s.ctx.Done():
		}
	}()
	published := make(chan struct{})
	go func() {
		defer close(published)
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-s.ctx.Done():
				return
			case <-s.app.Changes():
				s.publish()
			case <-ticker.C:
				s.publish()
			}
		}
	}()
	err := server.Serve(listener)
	s.Close()
	<-published
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}

func (s *Server) Close() {
	s.closeOnce.Do(func() {
		s.mu.Lock()
		s.cancel()
		server := s.http
		s.mu.Unlock()
		if server != nil {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			if err := server.Shutdown(ctx); err != nil {
				_ = server.Close()
			}
			cancel()
		}
		s.app.Close()
	})
}

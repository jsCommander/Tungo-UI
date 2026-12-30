// Package httpapi serves TunGo's authenticated local HTTP API and event stream.
package httpapi

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/http"
	"sync"
	"sync/atomic"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/updates"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo-app/vpn-backend/utils"
)

type Server struct {
	root         string
	runner       vpnconnection.TunnelRunner
	test         bool
	initPlatform func(context.Context, *Application) error
	app          *Application
	worker       sync.WaitGroup
	events       *events.Bus
	token        string
	ctx          context.Context
	cancel       context.CancelFunc
	updates      *updates.Service

	mu        sync.Mutex
	http      *http.Server
	closeOnce sync.Once
	requestID atomic.Uint64
}

// ConfigureUpdates is called before the local server starts serving requests.
func (s *Server) ConfigureUpdates(root string, enabled bool) {
	s.updates = updates.New(root, enabled, func(message string) {
		entry := journal.NewEntry("warn", message)
		entry.Component = "UPDATE"
		s.app.journal.Append(entry)
	})
	s.updates.Download = s.events.Download.BindValue(s.updates.Progress)
}

// New creates the local control server. Serve opens storage while accepting subscribers.
func New(root string, runner vpnconnection.TunnelRunner, test bool) (*Server, error) {
	var random [48]byte
	if _, err := rand.Read(random[:]); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &Server{
		root: root, runner: runner, test: test,
		events: events.New(ctx, hex.EncodeToString(random[:16])),
		token:  hex.EncodeToString(random[16:]), ctx: ctx, cancel: cancel,
	}, nil
}

// ConfigurePlatform registers work requiring migrated storage and a live journal.
// Initial service events and command admission wait for it to finish.
func (s *Server) ConfigurePlatform(init func(context.Context, *Application) error) {
	s.initPlatform = init
}

func (s *Server) open() error {
	stageChanged := func(stage string) {
		s.events.Startup(stage, nil)
	}
	started := time.Now()
	var migrating time.Time
	var migrationTime time.Duration
	db, err := database.OpenWithProgress(s.ctx, s.root, func(stage string) {
		switch stage {
		case "migrating":
			migrating = time.Now()
		case "loading":
			if !migrating.IsZero() {
				migrationTime = time.Since(migrating)
			}
		}
		stageChanged(stage)
	})
	if err != nil {
		return err
	}
	if err := s.ctx.Err(); err != nil {
		db.Close()
		return err
	}
	elapsed := time.Since(started)
	stageChanged("services")
	app, err := NewApplication(db, s.runner, s.test, s.events)
	if err != nil {
		db.Close()
		return err
	}
	app.journal.Append(journal.NewEntry("info", fmt.Sprintf("Database opened · elapsed_ms=%d · migration_ms=%d", elapsed.Milliseconds(), migrationTime.Milliseconds())))
	if s.initPlatform != nil {
		stageChanged("platform")
		if err := s.initPlatform(s.ctx, app); err != nil {
			app.Close()
			db.Close()
			return err
		}
	}
	s.mu.Lock()
	err = s.ctx.Err()
	if err == nil {
		s.app = app
	}
	s.mu.Unlock()
	if err != nil {
		app.Close()
		db.Close()
	}
	return err
}

func (s *Server) InstanceLockInfo(listener net.Listener) utils.TungoInstanceLockInfo {
	return utils.TungoInstanceLockInfo{Endpoint: "http://" + listener.Addr().String(), Token: s.token}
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
			if r.URL.Path == "/events" {
				routes.ServeHTTP(w, r)
				return
			}
			// Serialize startup cancellation with publication, never with commands.
			s.mu.Lock()
			starting := s.app == nil
			stop := starting && r.Method == http.MethodPost && r.URL.Path == "/shutdown"
			if stop {
				s.cancel()
			}
			s.mu.Unlock()
			if stop {
				writeJSON(w, http.StatusOK, struct{}{})
				go s.Close()
				return
			}
			if starting {
				writeError(w, http.StatusServiceUnavailable, "busy")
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
	s.worker.Add(2)
	s.mu.Unlock()

	go func() {
		select {
		case <-ctx.Done():
			s.Close()
		case <-s.ctx.Done():
		}
	}()
	go func() {
		defer s.worker.Done()
		if err := s.open(); err != nil {
			var failure *models.AppError
			if !errors.As(err, &failure) {
				failure = models.NewError("internal", "Application initialization failed")
			}
			s.events.Startup("failed", failure.CodeOnly())
			return
		}
		s.events.Ready()
	}()
	go func() {
		defer s.worker.Done()
		s.events.Run()
	}()
	err := server.Serve(listener)
	s.Close()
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
		s.worker.Wait()
		if s.app != nil {
			s.app.Close()
			s.app.db.Close()
		}
	})
}

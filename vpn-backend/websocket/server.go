package websocket

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"reflect"
	"sync"
	"time"

	ws "github.com/coder/websocket"
	"tungo-app/vpn-backend/connection"
	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/routing"
	"tungo-app/vpn-backend/savedconfigs"
)

type View struct {
	APIVersion int             `json:"api_version"`
	InstanceID string          `json:"instance_id"`
	Revision   uint64          `json:"revision"`
	View       connection.View `json:"view"`
}

type Server struct {
	controller    *connection.Controller
	test          bool
	token         string
	mu            sync.Mutex
	commands      sync.Mutex
	view          View
	clients       map[*peer]bool
	changed       chan struct{}
	stop          chan struct{}
	stopOnce      sync.Once
	closeOnce     sync.Once
	closing       bool
	lastPublished time.Time
	http          *http.Server
}

type peer struct {
	conn     *ws.Conn
	server   *Server
	ctx      context.Context
	cancel   context.CancelFunc
	replies  chan Message
	wake     chan struct{}
	mu       sync.Mutex
	latest   *Message
	inflight map[uint64]bool
	done     chan struct{}
	once     sync.Once
}

func New(store *savedconfigs.Store, session connection.TunnelRunner, test bool) (*Server, error) {
	var random [48]byte
	if _, err := rand.Read(random[:]); err != nil {
		return nil, err
	}
	s := &Server{
		test: test, token: hex.EncodeToString(random[16:]),
		clients: make(map[*peer]bool), changed: make(chan struct{}, 1),
		stop: make(chan struct{}),
	}
	s.controller = connection.NewController(store, session, s.Notify)
	s.view = View{Version, hex.EncodeToString(random[:16]), 1, s.controller.View()}
	return s, nil
}

func (s *Server) Manifest(listener net.Listener) Manifest {
	return Manifest{Version, "ws://" + listener.Addr().String() + "/control", s.token}
}

func (s *Server) Notify() {
	select {
	case s.changed <- struct{}{}:
	default:
	}
}

func (s *Server) Disconnect() { s.controller.Disconnect() }

func (s *Server) publish() {
	s.mu.Lock()
	defer s.mu.Unlock()
	v := s.controller.View()
	if reflect.DeepEqual(v, s.view.View) {
		return
	}
	previous, next := s.view.View, v
	previous.Snapshot.Stats, next.Snapshot.Stats = connection.Stats{}, connection.Stats{}
	if reflect.DeepEqual(previous, next) && time.Since(s.lastPublished) < time.Second {
		return
	}
	s.lastPublished = time.Now()
	s.view.Revision++
	s.view.View = v
	body, err := json.Marshal(s.view)
	if err != nil {
		return
	}
	for p, ready := range s.clients {
		if !ready {
			continue
		}
		p.mu.Lock()
		p.latest = &Message{Type: "event", Command: "view_changed", Body: body}
		p.mu.Unlock()
		select {
		case p.wake <- struct{}{}:
		default:
		}
	}
}

// Serve accepts only an IPv4 loopback listener. Browsers are not consumers of
// this local API: reject Origin headers and require the private bearer token.
func (s *Server) Serve(ctx context.Context, listener net.Listener) error {
	address, ok := listener.Addr().(*net.TCPAddr)
	if !ok || !address.IP.Equal(net.IPv4(127, 0, 0, 1)) {
		return errors.New("VPN control requires a 127.0.0.1 TCP listener")
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	defer s.Close()
	mux := http.NewServeMux()
	mux.HandleFunc("/control", func(w http.ResponseWriter, r *http.Request) {
		authorized := "Bearer " + s.token
		if r.Method != http.MethodGet || r.Host != listener.Addr().String() ||
			r.Header.Get("Origin") != "" ||
			subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte(authorized)) != 1 {
			http.Error(w, "Forbidden", http.StatusForbidden)
			return
		}
		s.mu.Lock()
		full := len(s.clients) >= 64 || s.closing
		s.mu.Unlock()
		if full {
			http.Error(w, "Unavailable", http.StatusServiceUnavailable)
			return
		}
		conn, err := ws.Accept(w, r, nil)
		if err != nil {
			return
		}
		conn.SetReadLimit(MaxPayload)
		peerCtx, peerCancel := context.WithCancel(ctx)
		p := &peer{
			conn: conn, server: s, ctx: peerCtx, cancel: peerCancel,
			replies: make(chan Message, QueueCapacity), wake: make(chan struct{}, 1),
			inflight: make(map[uint64]bool), done: make(chan struct{}),
		}
		s.mu.Lock()
		if s.closing || len(s.clients) >= 64 {
			s.mu.Unlock()
			p.closeTransport()
			return
		}
		s.clients[p] = false
		s.mu.Unlock()
		go p.write()
		p.read()
	})
	server := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second, MaxHeaderBytes: 8192}
	s.mu.Lock()
	if s.closing {
		s.mu.Unlock()
		_ = listener.Close()
		return nil
	}
	s.http = server
	s.mu.Unlock()
	go func() {
		select {
		case <-ctx.Done():
		case <-s.stop:
		}
		s.Close()
	}()
	go func() {
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-s.changed:
				s.publish()
			case <-ticker.C:
				s.publish()
			}
		}
	}()
	err := server.Serve(listener)
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}

func (s *Server) Close() {
	s.closeOnce.Do(func() {
		s.stopOnce.Do(func() { close(s.stop) })
		s.mu.Lock()
		s.closing = true
		for p := range s.clients {
			p.closeTransport()
		}
		server := s.http
		s.mu.Unlock()
		s.commands.Lock()
		s.controller.Close()
		s.commands.Unlock()
		if server != nil {
			_ = server.Close()
		}
	})
}

func (p *peer) closeTransport() {
	p.once.Do(func() {
		close(p.done)
		p.cancel()
		_ = p.conn.CloseNow()
	})
}

func (p *peer) close() {
	p.closeTransport()
	p.server.mu.Lock()
	delete(p.server.clients, p)
	p.server.mu.Unlock()
}

func (p *peer) respond(request Message, status string, value any) bool {
	body, err := json.Marshal(value)
	if err != nil {
		p.closeTransport()
		return false
	}
	select {
	case p.replies <- Message{Type: "response", ID: request.ID, Command: request.Command, Status: status, Body: body}:
		return true
	default:
		p.closeTransport()
		return false
	}
}

func (p *peer) read() {
	defer p.close()
	readCtx, stopHello := context.WithTimeout(p.ctx, 5*time.Second)
	defer stopHello()
	ready := false
	for {
		kind, data, err := p.conn.Read(readCtx)
		if err != nil || kind != ws.MessageText {
			return
		}
		var request Message
		if json.Unmarshal(data, &request) != nil || request.Type != "request" ||
			request.ID == 0 || request.ID > 1<<53-1 || request.Command == "" || request.Status != "" {
			return
		}
		p.mu.Lock()
		invalid := p.inflight[request.ID] || len(p.inflight) >= QueueCapacity
		if !invalid {
			p.inflight[request.ID] = true
		}
		p.mu.Unlock()
		if invalid {
			return
		}
		var args struct {
			APIVersion   int               `json:"api_version"`
			ProfileID    string            `json:"profile_id"`
			Name         string            `json:"name"`
			Content      string            `json:"content"`
			Routing      *routing.Settings `json:"routing"`
			ResetRouting bool              `json:"reset_routing"`
		}
		if json.Unmarshal(request.Body, &args) != nil {
			return
		}
		s := p.server
		if !ready {
			if request.Command != "hello" || args.APIVersion != Version {
				p.respond(request, "failed", failure.Error{Code: "api_version", Message: "Несовместимая версия управления VPN."})
				select {
				case <-p.done:
				case <-time.After(time.Second):
				}
				return
			}
			s.mu.Lock()
			ready = p.respond(request, "ok", s.view)
			s.clients[p] = ready
			s.mu.Unlock()
			stopHello()
			readCtx = p.ctx
			continue
		}
		s.commands.Lock()
		s.mu.Lock()
		closing := s.closing
		s.mu.Unlock()
		if closing {
			s.commands.Unlock()
			p.respond(request, "failed", failure.Error{Code: "closing", Message: "Управление VPN завершает работу."})
			continue
		}
		var operationErr error
		status := "ok"
		var result any = map[string]any{}
		switch request.Command {
		case "get_view":
			s.publish()
			s.mu.Lock()
			result = s.view
			s.mu.Unlock()
		case "import_profile":
			var profile savedconfigs.Info
			profile, operationErr = s.controller.ImportProfile(args.Name, []byte(args.Content))
			result = map[string]any{"profile_id": profile.ID}
		case "delete_profile":
			operationErr = s.controller.Delete(args.ProfileID)
		case "connect":
			if s.test {
				operationErr = &failure.Error{Code: "test_profile", Message: "Реальный VPN отключён в тестовом профиле."}
			} else {
				operationErr = s.controller.Connect(args.ProfileID)
				status = "accepted"
			}
		case "disconnect":
			if state := s.controller.View().Snapshot.State; state != "disconnected" && state != "error" {
				status = "accepted"
			}
			s.controller.Disconnect()
		case "clear_logs":
			s.controller.ClearLogs()
		case "set_routing":
			if args.Routing == nil {
				operationErr = &failure.Error{Code: "routing_invalid", Message: "Не переданы настройки маршрутизации."}
			} else {
				operationErr = s.controller.SaveRouting(*args.Routing, args.ResetRouting)
			}
			if operationErr == nil {
				s.publish()
				s.mu.Lock()
				result = s.view
				s.mu.Unlock()
			}
		case "apply_routing":
			if s.test {
				operationErr = &failure.Error{Code: "test_profile", Message: "Реальный VPN отключён в тестовом профиле."}
			} else {
				operationErr = s.controller.Reconnect()
				status = "accepted"
			}
		case "shutdown":
			s.mu.Lock()
			s.closing = true
			s.mu.Unlock()
			s.controller.Close()
			if stopped := s.controller.View().Snapshot.Error; stopped != nil &&
				(stopped.Code == "cleanup" || stopped.Code == "cleanup_timeout" || stopped.Code == "helper_lost") {
				operationErr = stopped
				s.mu.Lock()
				s.closing = false
				s.mu.Unlock()
			}
		default:
			operationErr = &failure.Error{Code: "command", Message: "Неизвестная команда управления VPN."}
		}
		if operationErr != nil {
			var safe *failure.Error
			if !errors.As(operationErr, &safe) {
				safe = &failure.Error{Code: "internal", Message: "Операция не выполнена."}
			}
			status, result = "failed", safe
		}
		p.respond(request, status, result)
		s.publish()
		s.commands.Unlock()
		if request.Command == "shutdown" && operationErr == nil {
			// Let Godot read the acknowledgement and close its WebSocket.
			// Closing immediately can discard unread packets in WebSocketPeer.
			closeCtx, cancel := context.WithTimeout(p.ctx, 5*time.Second)
			_, _, _ = p.conn.Read(closeCtx)
			cancel()
			s.stopOnce.Do(func() { close(s.stop) })
			return
		}
	}
}

func (p *peer) write() {
	defer p.close()
	for {
		var message Message
		select {
		case <-p.done:
			return
		case message = <-p.replies:
		default:
			select {
			case <-p.done:
				return
			case message = <-p.replies:
			case <-p.wake:
				select {
				case message = <-p.replies:
					select {
					case p.wake <- struct{}{}:
					default:
					}
				default:
					p.mu.Lock()
					if p.latest != nil {
						message = *p.latest
						p.latest = nil
					}
					p.mu.Unlock()
				}
			}
		}
		if message.Type == "" {
			continue
		}
		data, err := json.Marshal(message)
		if err != nil {
			return
		}
		writeCtx, cancel := context.WithTimeout(p.ctx, 5*time.Second)
		err = p.conn.Write(writeCtx, ws.MessageText, data)
		cancel()
		if err != nil {
			return
		}
		if message.Type == "response" {
			p.mu.Lock()
			delete(p.inflight, message.ID)
			p.mu.Unlock()
		}
	}
}

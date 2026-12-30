package httpapi

import (
	"context"
	"net/http"
	"time"

	ws "github.com/coder/websocket"
)

// Each connection owns its writes. The dispatcher never waits for the network.
func (s *Server) websocket(w http.ResponseWriter, r *http.Request) {
	conn, err := ws.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer conn.CloseNow()
	ctx := conn.CloseRead(r.Context())
	out, unsubscribe := s.events.Subscribe(ctx)
	defer unsubscribe()
	for {
		select {
		case <-ctx.Done():
			return
		case data, open := <-out:
			if !open {
				return
			}
			writeCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
			err := conn.Write(writeCtx, ws.MessageText, data)
			cancel()
			if err != nil {
				return
			}
		}
	}
}

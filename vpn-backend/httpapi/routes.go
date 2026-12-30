package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

const maxBody = 4 << 20

func (s *Server) routes() *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /state", func(w http.ResponseWriter, r *http.Request) {
		view, err := s.publish()
		if err != nil {
			writeError(w, http.StatusInternalServerError, "storage")
			return
		}
		writeJSON(w, http.StatusOK, view)
	})
	mux.Handle("GET /events", s.events)
	mux.HandleFunc("GET /journal", s.queryJournal)
	mux.HandleFunc("GET /journal/export", s.exportJournal)
	mux.HandleFunc("GET /sessions", s.sessions)
	mux.HandleFunc("DELETE /journal", s.command("clear_journal", false))
	mux.HandleFunc("POST /journal/events", s.command("record_events", true))
	mux.HandleFunc("POST /profiles", s.command("import_profile", true))
	mux.HandleFunc("PATCH /profiles/{id}", s.command("update_profile", true))
	mux.HandleFunc("DELETE /profiles/{id}", func(w http.ResponseWriter, r *http.Request) {
		s.execute(w, "delete_profile", Arguments{ProfileID: r.PathValue("id")})
	})
	mux.HandleFunc("POST /connect", s.command("connect", true))
	mux.HandleFunc("POST /disconnect", s.command("disconnect", false))
	mux.HandleFunc("POST /availability/check", func(w http.ResponseWriter, r *http.Request) {
		id := r.URL.Query().Get("request_id")
		if len(id) > 64 {
			writeError(w, http.StatusBadRequest, "availability_request")
			return
		}
		s.execute(w, "refresh_availability", Arguments{RequestID: id})
	})
	mux.HandleFunc("PUT /settings", s.command("set_settings", true))
	mux.HandleFunc("PUT /routing", s.command("set_routing", true))
	mux.HandleFunc("POST /routing/apply", s.command("apply_routing", false))
	mux.HandleFunc("POST /shutdown", func(w http.ResponseWriter, r *http.Request) {
		s.execute(w, "shutdown", Arguments{ExplicitExit: r.URL.Query().Get("exit") == "true"})
	})
	if s.updates != nil {
		mux.HandleFunc("GET /updates", func(w http.ResponseWriter, _ *http.Request) {
			writeJSON(w, http.StatusOK, s.updates.State())
		})
		mux.HandleFunc("POST /updates/check", func(w http.ResponseWriter, r *http.Request) {
			writeJSON(w, http.StatusOK, s.updates.Check(r.Context(), r.URL.Query().Get("current")))
		})
		mux.HandleFunc("POST /updates/download", func(w http.ResponseWriter, r *http.Request) {
			writeJSON(w, http.StatusOK, s.updates.StartDownload(s.ctx, r.URL.Query().Get("version")))
		})
		mux.HandleFunc("POST /updates/verify", func(w http.ResponseWriter, r *http.Request) {
			writeJSON(w, http.StatusOK, s.updates.VerifyDownload(r.URL.Query().Get("version")))
		})
	}
	return mux
}

func (s *Server) queryJournal(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	limit, limitErr := optionalInt(query.Get("limit"))
	before, beforeErr := optionalInt(query.Get("before_id"))
	if limitErr != nil || beforeErr != nil || limit < 0 || limit > models.MaxJournalQueryLimit {
		writeError(w, http.StatusBadRequest, "journal_query")
		return
	}
	filters := journalFilters(r)
	filters.Period = query.Get("period")
	filters.BeforeID, filters.Limit = before, int(limit)
	s.execute(w, "query_journal", Arguments{Query: filters})
}

func journalFilters(r *http.Request) models.JournalQuery {
	query := r.URL.Query()
	return models.JournalQuery{
		Search: query.Get("search"), Source: query.Get("source"), Level: query.Get("level"),
		Sources:   journalSelection(query.Get("sources"), query.Has("sources")),
		Levels:    journalSelection(query.Get("levels"), query.Has("levels")),
		Component: query.Get("component"), BackendRunID: query.Get("backend_run_id"), SessionID: query.Get("session_id"),
		From: query.Get("from"), Until: query.Get("until"),
	}
}

func journalSelection(value string, present bool) []string {
	if !present {
		return nil
	}
	if value == "" {
		return []string{}
	}
	return strings.Split(value, ",")
}

func (s *Server) exportJournal(w http.ResponseWriter, r *http.Request) {
	var content bytes.Buffer
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	var exportErr error
	if period := r.URL.Query().Get("period"); period != "" {
		exportErr = s.app.journal.ExportPeriod(ctx, period, &content)
	} else {
		exportErr = s.app.journal.Export(ctx, journalFilters(r), &content)
	}
	if exportErr != nil {
		var failure *models.AppError
		status, code := http.StatusInternalServerError, "journal_export"
		if errors.As(exportErr, &failure) && failure.Code == "journal_query" {
			status, code = http.StatusBadRequest, failure.Code
		}
		writeError(w, status, code)
		s.recordJournalExportFailure(fmt.Sprintf("GET /journal/export: HTTP %d: %v", status, exportErr))
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	filename := "TunGo-" + time.Now().Format("2006-01-02_15-04-05.000") + ".txt"
	w.Header().Set("Content-Disposition", `attachment; filename="`+filename+`"`)
	response := &statusResponse{ResponseWriter: w, status: http.StatusOK}
	http.ServeContent(response, r, filename, time.Time{}, bytes.NewReader(content.Bytes()))
	if response.bodyErr != nil {
		s.recordJournalExportFailure(fmt.Sprintf("GET /journal/export: send response (HTTP %d): %v", response.status, response.bodyErr))
	}
}

func (s *Server) recordJournalExportFailure(message string) {
	entry := journal.NewEntry("warn", message)
	entry.Component = "JOURNAL"
	s.app.journal.Append(entry)
	s.app.notify()
}

func (s *Server) sessions(w http.ResponseWriter, r *http.Request) {
	limit, err := optionalInt(r.URL.Query().Get("limit"))
	if err != nil || int64(int(limit)) != limit {
		writeError(w, http.StatusBadRequest, "session_query")
		return
	}
	s.execute(w, "get_sessions", Arguments{Limit: int(limit)})
}

func optionalInt(value string) (int64, error) {
	if value == "" {
		return 0, nil
	}
	return strconv.ParseInt(value, 10, 64)
}

func (s *Server) command(command string, body bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !body {
			s.execute(w, command, Arguments{})
			return
		}
		decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
		var args *Arguments
		err := decoder.Decode(&args)
		if err == nil && args != nil {
			err = decoder.Decode(new(json.RawMessage))
			if err == io.EOF {
				if id := r.PathValue("id"); id != "" {
					args.ProfileID = id
				}
				s.execute(w, command, *args)
				return
			}
		}
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeError(w, http.StatusRequestEntityTooLarge, "body_size")
			return
		}
		writeError(w, http.StatusBadRequest, "json")
	}
}

func (s *Server) execute(w http.ResponseWriter, command string, args Arguments) {
	result := s.app.Execute(command, args)
	if result.Status != "failed" && (command == "connect" || command == "disconnect" || command == "set_routing") {
		var err error
		result.Value, err = s.publish()
		if err != nil {
			result = failed(err)
		}
	}
	switch result.Status {
	case "failed":
		failure := result.Value.(*models.AppError)
		status := http.StatusBadRequest
		switch failure.Code {
		case "internal", "storage", "journal_storage", "cleanup", "cleanup_timeout", "helper_lost":
			status = http.StatusInternalServerError
		case "closing":
			status = http.StatusServiceUnavailable
		case "busy", "settings_conflict", "routing_conflict":
			status = http.StatusConflict
		}
		writeError(w, status, failure.Code)
	case "accepted":
		writeJSON(w, http.StatusAccepted, result.Value)
	default:
		writeJSON(w, http.StatusOK, result.Value)
	}
	if result.Shutdown {
		// Graceful HTTP shutdown waits for this handler to send the response.
		go s.Close()
	}
}

func writeError(w http.ResponseWriter, status int, code string) {
	public := models.PublicErrorCode(code)
	if response, ok := w.(*statusResponse); ok {
		response.errorCode = public.String()
	}
	writeJSON(w, status, public)
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

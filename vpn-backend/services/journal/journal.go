// Package journal collects safe application events and maintains a persistent journal.
package journal

import (
	"crypto/rand"
	"fmt"
	"os"
	"regexp"
	"slices"
	"sync"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
)

func NewEntry(level, message string) models.JournalEntry {
	return models.JournalEntry{Time: utils.UTCTimestamp(time.Now()), Level: level, Source: "SERVICE", Message: message}
}

type Journal struct {
	mu       sync.Mutex
	db       *database.Database
	entries  []models.JournalEntry
	revision uint64
	reset    uint64
	failure  error
	runID    string
}

func New(db *database.Database) (*Journal, error) {
	page, err := db.QueryJournal(models.JournalQuery{Limit: 500})
	if err != nil {
		return nil, err
	}
	slices.Reverse(page.Entries)
	return &Journal{db: db, entries: page.Entries, revision: 1, runID: rand.Text()}, nil
}

// Append runs outside the packet path. A storage failure remains visible while
// the bounded in-memory journal continues to work; it never stops VPN cleanup.
func (j *Journal) Append(entry models.JournalEntry) {
	j.mu.Lock()
	defer j.mu.Unlock()
	entry.BackendRunID = j.runID
	saved, err := j.db.AppendJournalEntry(entry)
	if err != nil {
		j.recordStorageFailure(err)
	} else {
		if saved.ID == 0 {
			return
		}
		entry = saved
	}
	j.remember(entry)
	j.revision++
}

func (j *Journal) RecordDiagnostics(entries ...models.JournalEntry) {
	j.mu.Lock()
	defer j.mu.Unlock()
	for i := range entries {
		entries[i].BackendRunID = j.runID
	}
	if err := j.db.AppendJournalDiagnostics(entries); err != nil {
		j.recordStorageFailure(err)
		for _, entry := range entries {
			j.remember(entry)
		}
	}
	j.revision++
}

func (j *Journal) remember(entry models.JournalEntry) {
	j.entries = append(j.entries, entry)
	if len(j.entries) > 500 {
		j.entries = j.entries[len(j.entries)-500:]
	}
}

func (j *Journal) Snapshot() ([]models.JournalEntry, uint64, string) {
	j.mu.Lock()
	defer j.mu.Unlock()
	return append([]models.JournalEntry{}, j.entries...), j.revision, j.failureMessage()
}

func (j *Journal) Status() (revision, reset uint64, failure string) {
	j.mu.Lock()
	defer j.mu.Unlock()
	return j.revision, j.reset, j.failureMessage()
}

func (j *Journal) failureMessage() string {
	if j.failure != nil {
		return "Не все события удалось сохранить в журнале. Проверьте доступ к данным приложения."
	}
	return ""
}

func (j *Journal) recordStorageFailure(err error) {
	firstFailure := j.failure == nil
	j.failure = err
	if firstFailure {
		fmt.Fprintf(os.Stderr, "[%s] [WARN] [JOURNAL] %s\n", utils.UTCTimestamp(time.Now()), j.failureMessage())
	}
}

func (j *Journal) Clear() error {
	j.mu.Lock()
	defer j.mu.Unlock()
	if err := j.db.ClearJournal(); err != nil {
		j.recordStorageFailure(err)
		return err
	}
	j.entries = []models.JournalEntry{}
	j.revision++
	j.reset++
	j.failure = nil
	return nil
}

func (j *Journal) Query(query models.JournalQuery) (models.JournalPage, error) {
	j.mu.Lock()
	defer j.mu.Unlock()
	page, err := j.db.QueryJournal(query)
	if err == nil && query.BeforeID == 0 && j.failure != nil {
		for _, entry := range j.entries {
			if entry.ID == 0 {
				page.Unsaved = append(page.Unsaved, entry)
			}
		}
	}
	return page, err
}

var clientID = regexp.MustCompile(`^[a-zA-Z0-9._:-]{1,128}$`)

func (j *Journal) RecordClientEvents(events []models.ClientEvent) error {
	if len(events) > 32 {
		return models.NewError("journal_event", "Слишком много событий интерфейса.")
	}
	for _, event := range events {
		if err := j.RecordClientEvent(event); err != nil {
			return err
		}
	}
	return nil
}

// Client events use audited codes. Raw UI text, imports and arbitrary error
// payloads can never be written to the persistent journal through this API.
func (j *Journal) RecordClientEvent(event models.ClientEvent) error {
	item, ok := clientEvents[event.Code]
	if !ok || !clientID.MatchString(event.ID) {
		return models.NewError("journal_event", "Неизвестное событие интерфейса.")
	}
	entry := NewEntry(item.level, item.message)
	entry.ClientID, entry.Source, entry.Component = event.ID, item.source, item.component
	j.Append(entry)
	_, _, failure := j.Status()
	if failure != "" {
		return models.NewError("journal_storage", failure)
	}
	return nil
}

type clientEventText struct{ source, level, component, message string }

var clientEvents = map[string]clientEventText{
	"profile_import_opened":    {"UI", "info", "PROFILES", "Открыта форма импорта"},
	"theme_system":             {"UI", "info", "APPEARANCE", "Выбрана тема: Системная"},
	"theme_light":              {"UI", "info", "APPEARANCE", "Выбрана тема: Светлая"},
	"theme_dark":               {"UI", "info", "APPEARANCE", "Выбрана тема: Тёмная"},
	"app_opened":               {"UI", "info", "APP", "Интерфейс открыт"},
	"app_resumed":              {"UI", "info", "APP", "Возврат в приложение. Запрошена сверка состояния со службой"},
	"connect_requested":        {"UI", "info", "CONNECTION", "Пользователь запросил подключение"},
	"disconnect_requested":     {"UI", "info", "CONNECTION", "Пользователь запросил отключение"},
	"profile_file_requested":   {"UI", "info", "PROFILES", "Запрошен импорт профиля из файла"},
	"profile_text_requested":   {"UI", "info", "PROFILES", "Запрошен импорт профиля из текста"},
	"profile_delete_requested": {"UI", "info", "PROFILES", "Пользователь подтвердил удаление профиля"},
	"control_ready":            {"UI", "info", "HTTP", "Состояние VPN получено через GET /state"},
	"control_unavailable":      {"UI", "warn", "HTTP", "Не удалось получить состояние VPN через GET /state"},
	"events_connected":         {"UI", "info", "WEBSOCKET", "Подписка на обновления VPN через WebSocket /events открыта"},
	"events_unavailable":       {"UI", "warn", "WEBSOCKET", "WebSocket /events недоступен. Состояние VPN проверяется через GET /state"},
	"command_failed":           {"UI", "warn", "COMMAND", "Команда интерфейса не выполнена или её результат неизвестен"},
	"page_home":                {"UI", "info", "NAVIGATION", "Открыт раздел: Главная"},
	"page_profiles":            {"UI", "info", "NAVIGATION", "Открыт раздел: Профили"},
	"page_settings":            {"UI", "info", "NAVIGATION", "Открыт раздел: Настройки"},
	"page_logs":                {"UI", "info", "NAVIGATION", "Открыт раздел: Логи"},
	"page_about":               {"UI", "info", "NAVIGATION", "Открыт раздел: О программе"},
	"page_appearance":          {"UI", "info", "NAVIGATION", "Открыт раздел: Внешний вид"},
	"page_routing":             {"UI", "info", "NAVIGATION", "Открыт раздел: Маршрутизация"},
	"page_sound":               {"UI", "info", "NAVIGATION", "Открыт раздел: Звук"},
}

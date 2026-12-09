// Package journal collects safe application events and maintains a persistent journal.
package journal

import (
	"regexp"
	"slices"
	"sync"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

func NewEntry(level, message string) models.LogEntry {
	return models.LogEntry{Time: time.Now().UTC().Format(time.RFC3339Nano), Level: level, Source: "SERVICE", Message: message}
}

type Journal struct {
	mu       sync.Mutex
	db       *database.Database
	entries  []models.LogEntry
	revision uint64
	failure  error
}

func New(db *database.Database) (*Journal, error) {
	page, err := db.QueryLogs(models.LogQuery{Limit: 500})
	if err != nil {
		return nil, err
	}
	slices.Reverse(page.Entries)
	return &Journal{db: db, entries: page.Entries, revision: 1}, nil
}

// Append runs outside the packet path. A storage failure remains visible while
// the bounded in-memory journal continues to work; it never stops VPN cleanup.
func (j *Journal) Append(entry models.LogEntry) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.prune()
	saved, err := j.db.AppendLog(entry)
	if err != nil {
		j.failure = err
	} else {
		if saved.ID == 0 {
			return
		}
		entry = saved
	}
	j.entries = append(j.entries, entry)
	if len(j.entries) > 500 {
		j.entries = j.entries[len(j.entries)-500:]
	}
	j.revision++
}

func (j *Journal) Snapshot() ([]models.LogEntry, uint64, string) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.prune()
	message := ""
	if j.failure != nil {
		message = "Не все события удалось сохранить в журнале. Проверьте доступ к данным приложения."
	}
	return append([]models.LogEntry{}, j.entries...), j.revision, message
}

func (j *Journal) prune() {
	cutoff := time.Now().UTC().Add(-database.LogRetention)
	before := len(j.entries)
	j.entries = slices.DeleteFunc(j.entries, func(entry models.LogEntry) bool {
		timestamp, err := time.Parse(time.RFC3339Nano, entry.Time)
		return err != nil || timestamp.Before(cutoff)
	})
	if len(j.entries) != before {
		j.revision++
	}
}

func (j *Journal) Clear() error {
	j.mu.Lock()
	defer j.mu.Unlock()
	if err := j.db.ClearLogs(); err != nil {
		j.failure = err
		return err
	}
	j.entries = []models.LogEntry{}
	j.revision++
	j.failure = nil
	return nil
}

func (j *Journal) Query(query models.LogQuery) (models.LogPage, error) {
	return j.db.QueryLogs(query)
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
	_, _, failure := j.Snapshot()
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
	"control_ready":            {"IPC", "info", "TRANSPORT", "WebSocket открыт. Версия управления VPN подтверждена"},
	"control_unavailable":      {"IPC", "warn", "TRANSPORT", "Связь со службой управления VPN недоступна"},
	"command_failed":           {"IPC", "warn", "COMMAND", "Команда интерфейса не выполнена или её результат неизвестен"},
	"page_home":                {"UI", "info", "NAVIGATION", "Открыт раздел: Главная"},
	"page_profiles":            {"UI", "info", "NAVIGATION", "Открыт раздел: Профили"},
	"page_settings":            {"UI", "info", "NAVIGATION", "Открыт раздел: Настройки"},
	"page_logs":                {"UI", "info", "NAVIGATION", "Открыт раздел: Журнал"},
	"page_about":               {"UI", "info", "NAVIGATION", "Открыт раздел: О программе"},
	"page_appearance":          {"UI", "info", "NAVIGATION", "Открыт раздел: Внешний вид"},
	"page_routing":             {"UI", "info", "NAVIGATION", "Открыт раздел: Маршрутизация"},
}

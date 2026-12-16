package journal

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"strings"
	"time"

	"tungo-app/vpn-backend/models"
)

// ExportPeriod exports a complete diagnostic interval, independently of the viewer.
func (j *Journal) ExportPeriod(ctx context.Context, period string, output io.Writer) error {
	var query models.JournalQuery
	now := time.Now()
	switch period {
	case "run":
		query.BackendRunID = j.runID
	case "today":
		midnight := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location())
		query.From = midnight.Format(time.RFC3339)
		query.Until = midnight.AddDate(0, 0, 1).Format(time.RFC3339)
	case "week":
		query.From = now.Add(-7 * 24 * time.Hour).Format(time.RFC3339)
	case "all":
	default:
		return models.NewError("journal_query", "Неизвестный период экспорта логов.")
	}
	return j.Export(ctx, query, output)
}

func (j *Journal) Export(ctx context.Context, query models.JournalQuery, output io.Writer) error {
	writer := bufio.NewWriter(output)
	clean := strings.NewReplacer("\r\n", " ", "\r", " ", "\n", " ")
	err := j.db.WalkJournal(ctx, query, func(entry models.JournalEntry) error {
		component := entry.Source
		if entry.Source == "SERVICE" && entry.Component == "HTTP" {
			component = entry.Component
		} else if entry.Component != "" {
			component += "/" + entry.Component
		}
		if entry.ProfileName != "" {
			component += " · " + entry.ProfileName
		}
		if entry.BackendRunID != "" {
			component += " · запуск " + entry.BackendRunID
		}
		if entry.SessionID != "" {
			component += " · сеанс " + entry.SessionID
		}
		if entry.RequestID != "" {
			component += " · запрос " + entry.RequestID
		}
		_, err := fmt.Fprintf(writer, "[%s] [%s] [%s] %s\n", entry.Time, strings.ToUpper(entry.Level),
			clean.Replace(component), clean.Replace(entry.Message))
		return err
	})
	if err != nil {
		return err
	}
	return writer.Flush()
}

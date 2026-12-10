package journal

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"strings"

	"tungo-app/vpn-backend/models"
)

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

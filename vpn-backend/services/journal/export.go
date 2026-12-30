package journal

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"strings"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
)

// ExportPeriod exports a complete diagnostic interval, independently of the viewer.
func (j *Journal) ExportPeriod(ctx context.Context, period string, output io.Writer) error {
	query := models.JournalQuery{Period: period}
	if err := j.applyPeriod(&query); err != nil {
		return err
	}
	return j.Export(ctx, query, output)
}

func (j *Journal) applyPeriod(query *models.JournalQuery) error {
	now := time.Now()
	switch query.Period {
	case "run":
		query.BackendRunID = j.runID
	case "hour":
		query.From = utils.UTCTimestamp(now.Add(-time.Hour))
	case "six_hours":
		query.From = utils.UTCTimestamp(now.Add(-6 * time.Hour))
	case "today":
		midnight := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location())
		query.From = midnight.Format(time.RFC3339)
		query.Until = midnight.AddDate(0, 0, 1).Format(time.RFC3339)
	case "three_days":
		query.From = utils.UTCTimestamp(now.Add(-3 * 24 * time.Hour))
	case "week":
		query.From = utils.UTCTimestamp(now.Add(-7 * 24 * time.Hour))
	case "all":
	default:
		return models.NewError("journal_query", "unknown journal period")
	}
	return nil
}

func (j *Journal) Export(ctx context.Context, query models.JournalQuery, output io.Writer) error {
	writer := bufio.NewWriter(output)
	exportedAt := utils.UTCTimestamp(time.Now())
	headerWritten := false
	clean := strings.NewReplacer("\r\n", " ", "\r", " ", "\n", " ")
	err := j.db.WalkJournal(ctx, query, func(entry models.JournalEntry) error {
		// An empty response tells the UI there are no entries to save.
		if !headerWritten {
			if _, err := fmt.Fprintf(writer, "Exported at: %s\n", exportedAt); err != nil {
				return err
			}
			headerWritten = true
		}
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
			component += " · run " + entry.BackendRunID
		}
		if entry.SessionID != "" {
			component += " · session " + entry.SessionID
		}
		if entry.RequestID != "" {
			component += " · request " + entry.RequestID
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

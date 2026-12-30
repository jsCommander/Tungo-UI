package journal

import (
	"context"
	"fmt"
	"os"
	"time"
)

// Clamp the day instead of letting AddDate roll April 30 back into March.
func retentionCutoff(now time.Time) time.Time {
	now = now.UTC()
	last := time.Date(now.Year(), now.Month()-1, 0, 0, 0, 0, 0, time.UTC)
	return time.Date(last.Year(), last.Month(), min(now.Day(), last.Day()),
		now.Hour(), now.Minute(), now.Second(), now.Nanosecond(), time.UTC)
}

// StartRetention returns a stop function that waits for the writer to finish.
func (j *Journal) StartRetention(notify func()) func() {
	return startRetention(j.db.PruneJournal, func() {
		j.recordWrite(nil)
		notify()
	})
}

func startRetention(prune func(context.Context, time.Time, int) (int64, error), changed func()) func() {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		const batch = 500
		timer := time.NewTimer(0)
		defer timer.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-timer.C:
			}
			// Include time spent waiting for the single writer in the batch budget.
			attempt, finish := context.WithTimeout(ctx, 500*time.Millisecond)
			removed, err := prune(attempt, retentionCutoff(time.Now()), batch)
			timedOut := attempt.Err() == context.DeadlineExceeded
			finish()
			if ctx.Err() != nil {
				return
			}
			if err != nil && timedOut {
				timer.Reset(time.Minute)
				continue
			}
			if err != nil {
				fmt.Fprintf(os.Stderr, "[WARN] [JOURNAL] source=service.journal · Could not prune expired entries: %v\n", err)
			}
			if removed > 0 {
				changed()
			}
			if removed == batch {
				timer.Reset(100 * time.Millisecond)
			} else {
				timer.Reset(time.Hour)
			}
		}
	}()
	return func() {
		cancel()
		<-done
	}
}

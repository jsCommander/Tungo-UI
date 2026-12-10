package utils

import "time"

func UTCTimestamp(value time.Time) string {
	return value.UTC().Format(time.RFC3339Nano)
}

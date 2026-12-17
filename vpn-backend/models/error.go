package models

import "fmt"

type AppError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

type ErrorCode struct {
	Code int `json:"code"`
	name string
}

func (e ErrorCode) String() string {
	return fmt.Sprintf("%d_%s", e.Code, e.name)
}

// Public numbers are stable. The symbolic keys remain in stored session errors
// and in the tunnel helper protocol.
var publicErrorNumbers = map[string]int{
	// 2xx: VPN backend and its control API
	"forbidden": 204,
	"json":      205,
	"body_size": 206,
	"command":   207,

	"internal":                 220,
	"profile_missing":          221,
	"invalid_profile":          222,
	"routing_conflict":         223,
	"duplicate":                224,
	"invalid_dns":              225,
	"invalid_keys":             226,
	"unsupported_transport":    227,
	"name":                     228,
	"import_size":              229,
	"storage":                  230,
	"storage_corrupt":          231,
	"routing_invalid":          232,
	"routing_inactive":         233,
	"routing_migration":        234,
	"routing_revision":         235,
	"routing_storage":          236,
	"routing_unsupported":      237,
	"settings_conflict":        238,
	"settings_invalid":         239,
	"closing":                  240,
	"journal_event":            241,
	"journal_export":           242,
	"journal_query":            243,
	"journal_storage":          244,
	"session_query":            245,
	"history_query":            246,
	"availability_request":     247,
	"availability_unavailable": 248,
	"test_profile":             249,
	"busy":                     250,
	"cleanup_required":         251,
	"session_failure":          252,

	// 4xx: privilege boundary and elevated tunnel process
	"permission":            401,
	"tun_setup":             402,
	"authorization":         404,
	"authorization_timeout": 405,
	"tun_configuration":     406,
	"vpn_conflict":          407,
	"installation":          408,
	"helper_lost":           409,
	"ipc":                   410,
	"cleanup_timeout":       411,
	"lock":                  413,
	"helper_busy":           416,
	"helper_failure":        417,

	// 5xx: VPN core
	"connection_timeout": 501,
	"connection":         502,
	"cleanup":            503,
	"configuration":      504,
	"core_tun_setup":     505,
	"core_busy":          506,
}

func PublicErrorCode(key string) ErrorCode {
	if code, ok := publicErrorNumbers[key]; ok {
		return ErrorCode{Code: code, name: key}
	}
	return ErrorCode{Code: publicErrorNumbers["internal"], name: "internal"}
}

func (e *AppError) CodeOnly() *ErrorCode {
	if e == nil {
		return nil
	}
	code := PublicErrorCode(e.Code)
	return &code
}

func (e *AppError) Error() string { return e.Message }

func NewError(code, message string) *AppError { return &AppError{Code: code, Message: message} }

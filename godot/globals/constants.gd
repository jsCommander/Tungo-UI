class_name Constants extends RefCounted

# --- Enums ---

enum ThemeMode { SYSTEM, LIGHT, DARK }
enum ConnectionState { DISCONNECTED, CONNECTING, CONNECTED, RECONNECTING, DISCONNECTING, ERROR }
enum Page { HOME, PROFILES, SETTINGS, LOGS, ABOUT, APPEARANCE, ROUTING, SOUND, UPDATE }
enum ErrorCode {
	NONE = 0,
	UI_ACTION_FAILED = 100,
	PROFILE_FILE_READ = 101,
	UI_SETTINGS_WRITE = 102,
	UI_SETTINGS_READ = 103,
	JOURNAL_EMPTY = 104,
	JOURNAL_PICKER = 105,
	JOURNAL_WRITE = 106,
	ROUTING_APPS = 107,
	REQUEST_REJECTED = 110,
	CONTROL_UNAVAILABLE = 111,
	OUTCOME_UNKNOWN = 112,
	CONTROL_START_FAILED = 113,
	COMMAND_BUSY = 114,
	CONNECTION_UNKNOWN = 115,
	ROUTING_STORAGE = 236,
	JOURNAL_STORAGE = 244,
	VPN_PERMISSION = 401,
	PERMISSION_PENDING = 415,
	MACOS_SERVICE_SETUP = 422,
	MACOS_SERVICE_INSTALL = 423,
	MACOS_SERVICE_CANCELLED = 424,
	UPDATE_CHECK_FAILED = 601,
	UPDATE_DOWNLOAD_FAILED = 602,
	UPDATE_VERIFY_FAILED = 603,
	UPDATE_VERSION_CHANGED = 604,
	UPDATE_CONTROL_FAILED = 605,
	UPDATE_RELEASE_OPEN_FAILED = 606,
	UPDATE_STORE_OPEN_FAILED = 607,
	UPDATE_INSTALL_UNAVAILABLE = 608,
	UPDATE_INSTALL_INVALID_LOCATION = 609,
	UPDATE_INSTALL_APK_MISSING = 610,
	UPDATE_INSTALL_APK_UNREADABLE = 611,
	UPDATE_INSTALL_WRONG_PACKAGE = 612,
	UPDATE_INSTALL_WRONG_VERSION = 613,
	UPDATE_INSTALL_NOT_NEWER = 614,
	UPDATE_INSTALL_APK_CHECK_FAILED = 615,
	UPDATE_INSTALL_PERMISSION_DENIED = 616,
	UPDATE_INSTALL_SETTINGS_FAILED = 617,
	UPDATE_INSTALL_URI_FAILED = 618,
	UPDATE_INSTALLER_MISSING = 619,
	UPDATE_INSTALL_ACCESS_DENIED = 620,
	UPDATE_INSTALL_LAUNCH_FAILED = 621,
	UPDATE_INSTALL_SHUTDOWN_FAILED = 622,
	UPDATE_INSTALL_FILE_MISSING = 623,
	UPDATE_INSTALL_REJECTED = 624,
}
enum Transport { WSS, UDP, TCP, UNKNOWN }
enum PowerIntent { NONE, CONNECT, DISCONNECT }
enum JournalSource { UI, CORE, SERVICE, IPC }
enum JournalExportPeriod { RUN, TODAY, WEEK, ALL, HOUR, SIX_HOURS, THREE_DAYS }
enum AlertKind { INFO, SUCCESS, WARNING, ERROR }
enum UiDensity { REGULAR, COMPACT }
# IDs are serialized in res://game_data/audio/app_sfx.tres.
enum Sfx { MASCOT = 0, BUTTON = 1, POWER_BUTTON = 2, SWITCH_ON = 3, SWITCH_OFF = 4 }

# --- Constants ---

const VERSION: String = "0.3.42"
const UI_SCALES: Array[float] = [1.0, 1.25, 1.5]
const PHONE_WIDTH: float = 600.0
const MASCOT_MAX_HEIGHT: float = 260.0
const FROG_ANGER_CYCLE_SECONDS: float = 4.2
const FROG_ANGER_TIMES: Vector4 = Vector4(0.15, 0.90, 2.15, 3.30)
const FROG_GRUMBLE_BURST_START: float = 0.95
const FROG_GRUMBLE_BURST_INTERVAL: float = 0.10
const FROG_GRUMBLE_FLIGHT_SECONDS: float = 1.55
const THEME_MODES: Array[String] = ["system", "light", "dark"]
const STATES: Array[String] = ["disconnected", "connecting", "connected", "reconnecting", "disconnecting", "error"]
const JOURNAL_SOURCES: Array[String] = ["UI", "CORE", "SERVICE", "IPC"]
const JOURNAL_EXPORT_PERIODS: Array[String] = ["run", "today", "week", "all", "hour", "six_hours", "three_days"]
const JOURNAL_EXPORT_LABELS: Dictionary[JournalExportPeriod, String] = {
	JournalExportPeriod.HOUR: "За последний час",
	JournalExportPeriod.RUN: "За эту сессию",
	JournalExportPeriod.SIX_HOURS: "За последние 6 часов",
	JournalExportPeriod.TODAY: "За этот день",
	JournalExportPeriod.THREE_DAYS: "За 3 дня",
	JournalExportPeriod.WEEK: "За неделю",
	JournalExportPeriod.ALL: "Весь журнал",
}
const PAGE_NAMES: Array[String] = ["Главная", "Профили", "Настройки", "Логи", "О программе", "Внешний вид", "Маршрутизация", "Звук", "Обновление"]

# --- Public ---

static func density_for_width(width: float) -> UiDensity:
	return UiDensity.COMPACT if width < PHONE_WIDTH else UiDensity.REGULAR

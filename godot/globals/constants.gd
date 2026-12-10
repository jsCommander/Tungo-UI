class_name Constants extends RefCounted

# --- Enums ---

enum ThemeMode { SYSTEM, LIGHT, DARK }
enum ConnectionState { DISCONNECTED, CONNECTING, CONNECTED, RECONNECTING, DISCONNECTING, ERROR }
enum Page { HOME, PROFILES, SETTINGS, LOGS, ABOUT, APPEARANCE, ROUTING }
enum Transport { WSS }
enum Layout { PHONE, TABLET, DESKTOP }
enum JournalSource { UI, CORE, SERVICE, IPC }
enum AlertKind { INFO, SUCCESS, WARNING, ERROR }

# --- Constants ---

const VERSION: String = "0.3.11"
const UI_SCALES: Array[float] = [1.0, 1.25, 1.5]
const PHONE_WIDTH: float = 600.0
const DESKTOP_WIDTH: float = 1000.0
const SESSION_ROW_WIDTH: float = 640.0
const METRICS_ROW_WIDTH: float = 360.0
const APPEARANCE_ROW_WIDTH: float = 480.0
const MASCOT_MAX_HEIGHT: float = 260.0
const FROG_ANGER_CYCLE_SECONDS: float = 4.2
const FROG_ANGER_TIMES: Vector4 = Vector4(0.15, 0.90, 2.15, 3.30)
const FROG_GRUMBLE_BURST_START: float = 0.95
const FROG_GRUMBLE_BURST_INTERVAL: float = 0.10
const FROG_GRUMBLE_FLIGHT_SECONDS: float = 1.55
const THEME_MODES: Array[String] = ["system", "light", "dark"]
const STATES: Array[String] = ["disconnected", "connecting", "connected", "reconnecting", "disconnecting", "error"]
const JOURNAL_SOURCES: Array[String] = ["UI", "CORE", "SERVICE", "IPC"]
const PAGE_NAMES: Array[String] = ["Главная", "Профили", "Настройки", "Журнал", "О программе", "Внешний вид", "Маршрутизация"]

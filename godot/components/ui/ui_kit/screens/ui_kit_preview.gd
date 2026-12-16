extends Control

# --- Enums ---

enum Page { HOME, PROFILES, LOGS, SETTINGS, ROUTING, APPEARANCE, ABOUT, IMPORT }

# --- Constants ---

const BUTTON: PackedScene = preload("res://components/ui/ui_kit/controls/ui_kit_button.tscn")
const MOBILE_SCROLL_TARGET_WIDTH: float = 48.0
const PAGE_TITLES: Array[String] = ["Главная", "Профили", "Логи", "Настройки", "Маршрутизация", "Внешний вид", "О программе", "Добавить профиль"]
const LOG_LINES: Array[String] = [
	"14:32:15  Подключение к домашнему серверу",
	"14:32:18  VPN подключён",
	"14:36:03  Проверка интернета запущена",
	"14:36:04  Контрольная загрузка завершена",
]

# --- @onready ---

@onready var receiver: MarginContainer = %Receiver
@onready var layout: BoxContainer = %Layout
@onready var navigation: BoxContainer = %Navigation
@onready var nav_seam: VSeparator = %NavSeam
@onready var home_nav: KitNavButton = %HomeNav
@onready var profiles_nav: KitNavButton = %ProfilesNav
@onready var logs_nav: KitNavButton = %LogsNav
@onready var settings_nav: KitNavButton = %SettingsNav
@onready var workspace: ScrollContainer = %Workspace
@onready var scroll_range: VScrollBar = workspace.get_v_scroll_bar()
@onready var scroll_rail: MarginContainer = %ScrollRail
@onready var page_scroll: VSlider = %PageScroll
@onready var header: HBoxContainer = %Header
@onready var back: Button = %Back
@onready var title: Label = %Title
@onready var pages: TabContainer = %Pages
@onready var home: KitDemoHome = %Home
@onready var add: Button = %Add
@onready var profile_rows: VBoxContainer = %ProfileRows
@onready var search_logs: LineEdit = %SearchLogs
@onready var log_text: RichTextLabel = %LogText
@onready var export_log: Button = %ExportLog
@onready var copy_log: Button = %CopyLog
@onready var log_feedback: Label = %LogFeedback
@onready var open_profiles: Button = %OpenProfiles
@onready var open_routing: Button = %OpenRouting
@onready var open_appearance: Button = %OpenAppearance
@onready var open_about: Button = %OpenAbout
@onready var open_logs: Button = %OpenLogs
@onready var russian_apps: KitSwitch = %RussianApps
@onready var routing_status: Label = %RoutingStatus
@onready var personal_app: KitSwitch = %PersonalApp
@onready var personal_status: Label = %PersonalStatus
@onready var theme_choice: OptionButton = %ThemeChoice
@onready var theme_feedback: Label = %ThemeFeedback
@onready var profile_name: LineEdit = %ProfileName
@onready var config: TextEdit = %Config
@onready var import_feedback: Label = %ImportFeedback
@onready var import_profile: Button = %ImportProfile
@onready var export_dialog: FileDialog = %ExportDialog

# --- State ---

var _page: Page = Page.HOME
var _import_from: Page = Page.HOME
var _phone: bool = false
var _profiles: Array[String] = ["Домашний сервер", "Резервный сервер", "Рабочий сервер"]
var _selected: int = 0
var _profiles_locked: bool = true
var _export_snapshot: String = ""
var _nav: Array[KitNavButton] = []
var _log_lines: Array[String] = []

# --- Lifecycle ---

func _ready() -> void:
	_nav = [home_nav, profiles_nav, logs_nav, settings_nav]
	for index: int in _nav.size():
		_nav[index].pressed.connect(_show_page.bind(index as Page))
	back.pressed.connect(_on_back_pressed)
	home.import_requested.connect(_open_import.bind(Page.HOME))
	home.profile_selected.connect(_on_profile_selected)
	home.profile_lock_changed.connect(_on_profile_lock_changed)
	home.demo_event.connect(_on_demo_event)
	add.pressed.connect(_open_import.bind(Page.PROFILES))
	open_profiles.pressed.connect(_show_page.bind(Page.PROFILES))
	open_logs.pressed.connect(_show_page.bind(Page.LOGS))
	open_routing.pressed.connect(_show_page.bind(Page.ROUTING))
	open_appearance.pressed.connect(_show_page.bind(Page.APPEARANCE))
	open_about.pressed.connect(_show_page.bind(Page.ABOUT))
	russian_apps.toggled.connect(_on_russian_apps_toggled)
	personal_app.toggled.connect(_on_personal_app_toggled)
	for option: String in ["Системная", "Светлая · Marantz", "Тёмная"]:
		theme_choice.add_item(option)
	theme_choice.select(1)
	theme_choice.item_selected.connect(_on_theme_selected)
	search_logs.text_changed.connect(_on_log_search_changed)
	copy_log.pressed.connect(_on_copy_log_pressed)
	export_log.pressed.connect(_on_export_log_pressed)
	export_dialog.file_selected.connect(_on_export_file_selected)
	export_dialog.canceled.connect(_on_export_canceled)
	import_profile.pressed.connect(_on_import_pressed)
	scroll_range.changed.connect(_sync_page_scroll)
	scroll_range.value_changed.connect(_on_workspace_scrolled)
	page_scroll.value_changed.connect(_on_page_scroll_changed)
	page_scroll.gui_input.connect(_on_page_scroll_input)
	resized.connect(_on_resized)
	_refresh_profiles()
	_log_lines.assign(LOG_LINES)
	_refresh_recent_log()
	_on_log_search_changed("")
	_on_resized()
	_sync_page_scroll.call_deferred()


# --- Handlers ---

func _on_resized() -> void:
	var density: Constants.UiDensity = Constants.density_for_width(size.x)
	_phone = density == Constants.UiDensity.COMPACT
	layout.vertical = _phone
	layout.move_child(navigation, -1 if _phone else 0)
	layout.add_theme_constant_override("separation", 10 if _phone else 8)
	nav_seam.visible = not _phone
	navigation.vertical = not _phone
	navigation.custom_minimum_size.x = 0.0 if _phone else clampf(size.x * 0.145, 128.0, 180.0)
	home_nav.alignment = HORIZONTAL_ALIGNMENT_CENTER if _phone else HORIZONTAL_ALIGNMENT_LEFT
	settings_nav.alignment = home_nav.alignment
	profiles_nav.visible = not _phone
	logs_nav.visible = not _phone
	open_profiles.visible = _phone
	open_logs.visible = _phone
	receiver.add_theme_constant_override("margin_left", 0 if _phone else 6)
	receiver.add_theme_constant_override("margin_right", 0 if _phone else 2)
	receiver.add_theme_constant_override("margin_top", 2 if _phone else 4)
	receiver.add_theme_constant_override("margin_bottom", 8 if _phone else 4)
	var plate_width: float = size.x - 12.0
	var plate_height: float = size.y - 12.0
	receiver.custom_minimum_size = Vector2(plate_width, plate_height)
	var rail_margins: int = scroll_rail.get_theme_constant("margin_left") + scroll_rail.get_theme_constant("margin_right")
	var mobile_rail_width: float = MOBILE_SCROLL_TARGET_WIDTH + rail_margins
	scroll_rail.custom_minimum_size.x = mobile_rail_width if _phone else 25.0
	page_scroll.custom_minimum_size.x = MOBILE_SCROLL_TARGET_WIDTH if _phone else 24.0
	page_scroll.theme_type_variation = &"KitTouchVerticalScale" if _phone else &"KitVerticalScale"
	var content_width: float = plate_width - receiver.get_theme_constant("margin_left") - receiver.get_theme_constant("margin_right")
	if not _phone:
		content_width -= navigation.get_combined_minimum_size().x + nav_seam.get_combined_minimum_size().x
		content_width -= 2 * layout.get_theme_constant("separation")
	var content_height: float = plate_height - receiver.get_theme_constant("margin_top") - receiver.get_theme_constant("margin_bottom")
	workspace.theme_type_variation = &"" if _phone else &"KitDesktopPage"
	var insets: Vector2 = workspace.get_theme_stylebox("panel").get_minimum_size()
	content_width -= insets.x
	content_height -= insets.y
	if _phone:
		content_height -= navigation.get_combined_minimum_size().y + layout.get_theme_constant("separation")
	home.set_preview_layout(density, content_width, content_height)
	_present_page()


func _on_workspace_scrolled(_value: float) -> void:
	_sync_page_scroll()


func _on_page_scroll_changed(value: float) -> void:
	workspace.scroll_vertical = roundi(page_scroll.max_value - value)


func _on_page_scroll_input(event: InputEvent) -> void:
	var mouse: InputEventMouseButton = event as InputEventMouseButton
	if mouse == null or not mouse.pressed:
		return
	match mouse.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			workspace.scroll_vertical -= roundi(48.0 * mouse.factor)
		MOUSE_BUTTON_WHEEL_DOWN:
			workspace.scroll_vertical += roundi(48.0 * mouse.factor)


func _on_back_pressed() -> void:
	_show_page(_import_from if _page == Page.IMPORT else Page.SETTINGS)


func _on_profile_selected(index: int) -> void:
	_selected = index
	_refresh_profiles()


func _on_profile_lock_changed(locked: bool) -> void:
	_profiles_locked = locked
	_refresh_profiles()


func _on_demo_event(message: String) -> void:
	_log_lines.append("%s  %s" % [Time.get_time_string_from_system(), message])
	_refresh_recent_log()
	_on_log_search_changed(search_logs.text)


func _on_russian_apps_toggled(enabled: bool) -> void:
	routing_status.text = "СберБанк Онлайн · без VPN по набору" if enabled else "СберБанк Онлайн · через VPN"


func _on_personal_app_toggled(enabled: bool) -> void:
	personal_status.text = "Без VPN · личное правило" if enabled else "Через VPN"


func _on_theme_selected(index: int) -> void:
	theme_feedback.text = "В демо показана светлая тема Marantz." if index == 1 else "Для этой темы отдельный макет пока не задан."


func _on_log_search_changed(query: String) -> void:
	var matched: PackedStringArray = PackedStringArray()
	for line: String in _log_lines:
		if query.is_empty() or line.containsn(query):
			matched.append(line)
	log_text.text = "\n".join(matched)
	copy_log.disabled = matched.is_empty()
	export_log.disabled = matched.is_empty()


func _on_copy_log_pressed() -> void:
	DisplayServer.clipboard_set(log_text.text)
	_show_log_feedback("Лог скопирован.")


func _on_export_log_pressed() -> void:
	_export_snapshot = log_text.text
	export_dialog.popup_centered(Vector2i(mini(560, int(size.x) - 16), mini(430, int(size.y) - 16)))


func _on_export_file_selected(path: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_show_log_feedback("Не удалось открыть файл.")
	else:
		var saved: bool = file.store_string(_export_snapshot)
		file.close()
		_show_log_feedback("Лог сохранён." if saved else "Не удалось записать лог.")
	_export_snapshot = ""


func _on_export_canceled() -> void:
	_export_snapshot = ""


func _on_import_pressed() -> void:
	var parser: JSON = JSON.new()
	if parser.parse(config.text) != OK or not parser.data is Dictionary or (parser.data as Dictionary).is_empty():
		import_feedback.text = "Введите непустой JSON-объект."
		import_feedback.show()
		config.grab_focus()
		return
	var given_name: String = profile_name.text.strip_edges()
	_profiles.append(given_name if not given_name.is_empty() else "Новый профиль")
	_refresh_profiles()
	_show_page(Page.PROFILES)


# --- Private ---

func _sync_page_scroll() -> void:
	var limit: float = maxf(0.0, scroll_range.max_value - scroll_range.page)
	page_scroll.set_block_signals(true)
	page_scroll.max_value = limit
	page_scroll.set_value_no_signal(limit - scroll_range.value)
	page_scroll.set_block_signals(false)
	page_scroll.visible = limit > 0.0


func _refresh_recent_log() -> void:
	var latest: Array[String] = _log_lines.slice(-3)
	home.present_recent_log(latest)


func _show_page(page: Page) -> void:
	_page = page
	workspace.scroll_vertical = 0
	_present_page()


func _present_page() -> void:
	var scroll_enabled: bool = _page != Page.HOME
	workspace.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER if scroll_enabled else ScrollContainer.SCROLL_MODE_DISABLED
	scroll_rail.visible = scroll_enabled
	if not scroll_enabled:
		workspace.scroll_vertical = 0
	pages.current_tab = _page
	header.visible = _page != Page.HOME
	title.text = PAGE_TITLES[_page]
	var nested: bool = _page >= Page.ROUTING or (_phone and _page in [Page.PROFILES, Page.LOGS])
	back.visible = nested
	var active: Page = Page.SETTINGS if nested else _page
	for index: int in _nav.size():
		_nav[index].set_current(index == active)


func _open_import(from: Page) -> void:
	_import_from = from
	profile_name.clear()
	config.clear()
	import_feedback.hide()
	_show_page(Page.IMPORT)


func _refresh_profiles() -> void:
	home.present_profiles(_profiles, _selected)
	for child: Node in profile_rows.get_children():
		profile_rows.remove_child(child)
		child.queue_free()
	for index: int in _profiles.size():
		var button: Button = BUTTON.instantiate() as Button
		button.text = _profiles[index] if index != _selected else _profiles[index] + "  ✓"
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.toggle_mode = true
		button.set_pressed_no_signal(index == _selected)
		button.disabled = _profiles_locked
		button.pressed.connect(_on_profile_selected.bind(index))
		profile_rows.add_child(button)


func _show_log_feedback(message: String) -> void:
	log_feedback.text = message
	log_feedback.show()

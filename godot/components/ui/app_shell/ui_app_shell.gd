class_name AppShell extends CanvasLayer

# --- Constants ---

const PROFILE_ROW: PackedScene = preload("res://components/ui/profile_row/ui_profile_row.tscn")

# --- Signals ---

signal import_requested
signal connection_requested(profile_id: String)
signal disconnection_requested
signal profile_delete_requested(profile_id: String)
signal logs_clear_requested
signal logs_export_requested(content: String)
signal journal_requested(query: JournalQuery)
signal mascot_petted
signal routing_requested(settings: AppRoutingSettings, reset: bool)
signal app_catalog_requested

# --- @onready ---

@onready var root: PanelContainer = %Root
@onready var tape_header: TapeHeader = %TapeHeader
@onready var title_label: Label = tape_header.title_label
@onready var window_header: MarginContainer = %WindowHeader
@onready var nav_home: Button = %HomeNav
@onready var nav_profiles: Button = %ProfilesNav
@onready var nav_settings: Button = %SettingsNav
@onready var nav_logs: Button = %LogsNav
@onready var nav_about: Button = %AboutNav
@onready var pages: TabContainer = %Pages
@onready var picker: OptionButton = %ProfilePicker
@onready var profile_selection: PanelContainer = %ProfileSelection
@onready var add_button: Button = %AddProfile
@onready var profiles_import: Button = %ProfilesImport
@onready var power: Button = %Power
@onready var status_label: Label = %Status
@onready var detail: Label = %Detail
@onready var rates: Label = %Rates
@onready var totals: Label = %Totals
@onready var session_time: Label = %SessionTime
@onready var traffic_metrics: GridContainer = %TrafficMetrics
@onready var about_version: Label = %AboutVersion
@onready var alert: AppAlert = %Alert
@onready var alert_placement: MarginContainer = %AlertPlacement
@onready var theme_picker: OptionButton = %ThemePicker
@onready var profile_rows: VBoxContainer = %ProfileRows
@onready var profiles_empty: Label = %ProfilesEmpty
@onready var log_search: LineEdit = %LogSearch
@onready var log_source: OptionButton = %LogSourceFilter
@onready var log_follow: CheckButton = %LogFollow
@onready var log_text: RichTextLabel = %LogText
@onready var log_copy: Button = %LogCopy
@onready var log_export: Button = %LogExport
@onready var log_clear: Button = %LogClear
@onready var export_dialog: FileDialog = %ExportLogsDialog
@onready var layout: HBoxContainer = %Layout
@onready var sidebar: PanelContainer = %Sidebar
@onready var page_scroll: ScrollContainer = %Content
@onready var bottom_navigation: BottomNavigation = %BottomNavigation
@onready var settings_sections: IndustrialPanel = %SettingsSections
@onready var section_appearance: Button = %SectionAppearance
@onready var section_profiles: Button = %SectionProfiles
@onready var section_routing: Button = %SectionRouting
@onready var routing_page: RoutingPage = %RoutingPage
@onready var section_logs: Button = %SectionLogs
@onready var section_about: Button = %SectionAbout
@onready var appearance_back: Button = %AppearanceBack
@onready var mascot_stage: MascotStage = %MainMascot
@onready var mascot: FrogMascot = mascot_stage.mascot
@onready var home_grid: BoxContainer = %HomeGrid
@onready var actuator: PanelContainer = %Actuator
@onready var actuator_column: VBoxContainer = %ActuatorColumn
@onready var session_panel: IndustrialPanel = %SessionPanel
@onready var session_body: BoxContainer = %SessionBody
@onready var session_status: VBoxContainer = %SessionStatus
@onready var appearance_panel: IndustrialPanel = %Appearance
@onready var appearance_row: GridContainer = %Row

# --- State ---

var _view: VpnView = VpnView.new()
var _signature: String = "initial"
var _displayed_logs: Array[VpnLogEntry] = []
var _local_logs: Array[VpnLogEntry] = []
var _log_signature: String = ""
var _navigation: Array[Button] = []
var layout_mode: Constants.Layout = Constants.Layout.DESKTOP
var _modal_active: bool = false
var _log_follow_queued: bool = false
var _export_content: String = ""
var _exporting: bool = false
var _status_message: String = ""
var _journal_entries: Array[VpnLogEntry] = []
var _journal_pending: bool = false
var _journal_query: JournalQuery
var _journal_cursor: int = 0
var _journal_has_more: bool = false
var _journal_loaded: bool = false

# --- Lifecycle ---

func _input(event: InputEvent) -> void:
	if _modal_active or pages.current_tab != Constants.Page.LOGS or not log_follow.button_pressed:
		return
	# Touch drags may be consumed by the selectable log text before gui_input
	# reaches its ScrollContainer. Stop following at the user's gesture boundary.
	if event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event as InputEventScreenDrag
		if not is_zero_approx(drag.relative.y) and page_scroll.get_global_rect().has_point(drag.position):
			_on_log_scroll_started()
	elif event is InputEventMouseButton:
		var mouse: InputEventMouseButton = event as InputEventMouseButton
		if page_scroll.get_global_rect().has_point(mouse.position):
			_on_log_scroll_input(event)
	elif event is InputEventPanGesture:
		var pan: InputEventPanGesture = event as InputEventPanGesture
		if not is_zero_approx(pan.delta.y) and page_scroll.get_global_rect().has_point(pan.position):
			_on_log_scroll_started()


func _ready() -> void:
	_navigation = [nav_home, nav_profiles, nav_settings, nav_logs, nav_about]
	get_window().content_scale_size = Vector2i.ZERO
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	get_viewport().size_changed.connect(_on_viewport_resized)
	actuator.resized.connect(_on_actuator_resized)
	session_body.resized.connect(_on_session_resized)
	appearance_panel.resized.connect(_on_appearance_resized)
	alert.presentation_changed.connect(alert_placement.set_visible)
	bottom_navigation.page_requested.connect(show_page)
	section_appearance.pressed.connect(show_page.bind(Constants.Page.APPEARANCE))
	section_profiles.pressed.connect(show_page.bind(Constants.Page.PROFILES))
	section_routing.pressed.connect(show_page.bind(Constants.Page.ROUTING))
	routing_page.back_requested.connect(show_page.bind(Constants.Page.SETTINGS))
	routing_page.settings_requested.connect(func(settings: AppRoutingSettings, reset: bool) -> void: routing_requested.emit(settings, reset))
	routing_page.catalog_requested.connect(func() -> void: app_catalog_requested.emit())
	routing_page.scroll_reset_requested.connect(_on_scroll_reset_requested)
	section_logs.pressed.connect(show_page.bind(Constants.Page.LOGS))
	section_about.pressed.connect(show_page.bind(Constants.Page.ABOUT))
	appearance_back.pressed.connect(show_page.bind(Constants.Page.SETTINGS))
	mascot_stage.petted.connect(_on_mascot_petted)
	for index: int in _navigation.size():
		_navigation[index].pressed.connect(_on_page_selected.bind(index))
	for button: Button in [add_button, profiles_import]:
		button.pressed.connect(_on_import_requested)
	power.pressed.connect(_on_power_pressed)
	picker.item_selected.connect(_on_profile_selected)
	theme_picker.add_item("Системная", Constants.ThemeMode.SYSTEM)
	theme_picker.add_item("Светлая", Constants.ThemeMode.LIGHT)
	theme_picker.add_item("Тёмная", Constants.ThemeMode.DARK)
	theme_picker.item_selected.connect(_on_theme_selected)
	log_source.add_item("Источник: все")
	for source: String in Constants.LOG_SOURCES:
		log_source.add_item("Источник: " + source)
	log_search.text_changed.connect(_on_log_search)
	log_source.item_selected.connect(_on_log_filter)
	log_follow.toggled.connect(_on_log_follow)
	page_scroll.gui_input.connect(_on_log_scroll_input)
	page_scroll.get_v_scroll_bar().gui_input.connect(_on_log_scroll_input)
	page_scroll.get_v_scroll_bar().changed.connect(_queue_log_follow)
	page_scroll.get_v_scroll_bar().value_changed.connect(_on_log_scroll_value)
	page_scroll.scroll_started.connect(_on_log_scroll_started)
	log_copy.pressed.connect(_on_log_copy)
	log_export.pressed.connect(_on_log_export)
	log_clear.pressed.connect(_on_log_clear)
	export_dialog.file_selected.connect(_on_logs_file_selected)
	export_dialog.canceled.connect(_on_logs_export_canceled)
	about_version.text = "Версия " + Constants.VERSION
	apply_appearance()
	present(_view)
	_on_viewport_resized()


# --- Handlers ---

func _on_viewport_resized() -> void:
	var width: float = get_viewport().get_visible_rect().size.x
	layout_mode = UiLayout.for_width(width)
	var phone: bool = layout_mode == Constants.Layout.PHONE
	# Gutters belong to the content, never outside the shared scrollbar.
	var outer: StyleBox = root.theme.get_stylebox("panel", "AppPanel").duplicate() as StyleBox
	outer.content_margin_left = 0.0 if phone else 20.0
	outer.content_margin_right = 0.0
	outer.content_margin_bottom = 88.0 if phone else 20.0
	root.add_theme_stylebox_override("panel", outer)
	var padding: StyleBoxEmpty = StyleBoxEmpty.new()
	padding.content_margin_left = 20.0
	padding.content_margin_right = 16.0
	padding.content_margin_top = 0.0 if phone else 4.0
	padding.content_margin_bottom = 16.0
	pages.add_theme_stylebox_override("panel", padding)
	sidebar.visible = not phone
	bottom_navigation.visible = phone
	sidebar.custom_minimum_size.x = UiLayout.sidebar_width(layout_mode)
	alert_placement.add_theme_constant_override("margin_right", 16 + ceili(page_scroll.get_v_scroll_bar().get_combined_minimum_size().x))
	_on_actuator_resized()
	_on_session_resized()
	_on_appearance_resized()


func _on_actuator_resized() -> void:
	var available: float = actuator.size.x - actuator.get_theme_stylebox("panel").get_minimum_size().x
	power.custom_minimum_size = UiLayout.power_size(available)
	power.add_theme_font_size_override("font_size", UiLayout.power_font_size(available))
	actuator_column.add_theme_constant_override("separation", UiLayout.actuator_gap(available))


func _on_session_resized() -> void:
	var available: float = session_body.size.x
	session_body.vertical = UiLayout.vertical_session(available)
	traffic_metrics.columns = UiLayout.metrics_columns(available, layout_mode)


func _on_appearance_resized() -> void:
	var available: float = appearance_panel.size.x - appearance_panel.get_theme_stylebox("panel").get_minimum_size().x
	appearance_row.columns = UiLayout.appearance_columns(available)


func _on_mascot_petted() -> void:
	mascot_petted.emit()


func _on_scroll_reset_requested() -> void:
	page_scroll.scroll_vertical = 0


func _on_page_selected(index: int) -> void:
	show_page(index as Constants.Page)


func _on_import_requested() -> void:
	import_requested.emit()


func _on_power_pressed() -> void:
	power.set_pressed_no_signal(_view.snapshot.state == Constants.ConnectionState.CONNECTED)
	if _view.snapshot.is_active():
		disconnection_requested.emit()
	elif _view.profiles.is_empty():
		import_requested.emit()
	else:
		connection_requested.emit(SD.selected_profile_id)


func _on_profile_selected(index: int) -> void:
	SD.select_profile(_view.profiles[index].id)
	_signature = ""
	present(_view)


func _on_row_selected(profile_id: String) -> void:
	SD.select_profile(profile_id)
	_signature = ""
	present(_view)


func _on_profile_delete_requested(profile_id: String) -> void:
	profile_delete_requested.emit(profile_id)


func _on_theme_selected(index: int) -> void:
	SB.ui_event.emit("APPEARANCE", "Выбрана тема: " + theme_picker.get_item_text(index))
	SD.set_theme_mode(index as Constants.ThemeMode)


func _on_log_search(_text: String) -> void:
	_request_journal()
	_render_logs()


func _on_log_filter(_index: int) -> void:
	_request_journal()
	_render_logs()


func _on_log_follow(enabled: bool) -> void:
	if enabled:
		_queue_log_follow()


func _on_log_scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse: InputEventMouseButton = event as InputEventMouseButton
		if mouse.pressed and (mouse.button_index == MOUSE_BUTTON_WHEEL_UP or (mouse.button_index == MOUSE_BUTTON_LEFT and page_scroll.get_v_scroll_bar().get_global_rect().has_point(mouse.global_position))):
			_on_log_scroll_started()
	elif event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if key.pressed and key.keycode in [KEY_UP, KEY_PAGEUP, KEY_HOME]:
			_on_log_scroll_started()


func _on_log_scroll_started() -> void:
	if pages.current_tab == Constants.Page.LOGS:
		log_follow.set_pressed_no_signal(false)
		if page_scroll.scroll_vertical == 0:
			_request_journal(true)


func _on_log_scroll_value(value: float) -> void:
	if pages.current_tab == Constants.Page.LOGS and not log_follow.button_pressed and value <= 1.0:
		_request_journal(true)


func _on_log_copy() -> void:
	DisplayServer.clipboard_set(log_text.get_parsed_text())


func _on_log_export() -> void:
	if _exporting:
		return
	_export_content = log_text.get_parsed_text()
	if _export_content.is_empty():
		show_notice("Нет записей для сохранения.", Constants.AlertKind.WARNING)
		return
	_exporting = true
	log_export.disabled = true
	if OS.has_feature("android"):
		logs_export_requested.emit(_export_content)
		_export_content = ""
	else:
		export_dialog.popup_centered()


func _on_log_clear() -> void:
	logs_clear_requested.emit()


func _on_logs_file_selected(path: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		finish_logs_export("Не удалось сохранить журнал в выбранный файл.")
		return
	file.store_string(_export_content)
	file.flush()
	var written: bool = file.get_error() == OK and file.get_length() == _export_content.to_utf8_buffer().size()
	file.close()
	if written:
		var saved: FileAccess = FileAccess.open(path, FileAccess.READ)
		written = saved != null and saved.get_as_text() == _export_content
	finish_logs_export("Журнал сохранён." if written else "Не удалось записать журнал полностью. Повторите сохранение.", Constants.AlertKind.SUCCESS if written else Constants.AlertKind.ERROR)


func _on_logs_export_canceled() -> void:
	finish_logs_export("")

# --- Public ---

func apply_appearance() -> void:
	root.theme = SD.current_theme()
	window_header.theme = root.theme
	bottom_navigation.theme = root.theme
	alert.theme = root.theme
	bottom_navigation.present(pages.current_tab as Constants.Page)
	export_dialog.theme = root.theme
	theme_picker.select(SD.theme_mode)
	var display_scale: float = SD.ui_scale * VPN.display_scale()
	get_window().content_scale_factor = display_scale
	get_window().min_size = Vector2i(Vector2(320, 480) * display_scale)
	_log_signature = ""
	_render_logs()
	_on_viewport_resized()


func show_page(page: Constants.Page) -> void:
	if pages.current_tab != page:
		SB.ui_event.emit("NAVIGATION", "Открыт раздел: " + Constants.PAGE_NAMES[page])
		page_scroll.scroll_vertical = 0
	pages.current_tab = page
	var navigation_page: Constants.Page = Constants.Page.SETTINGS if page in [Constants.Page.APPEARANCE, Constants.Page.ROUTING] else page
	for index: int in _navigation.size():
		_navigation[index].set_pressed_no_signal(index == navigation_page)
	picker.visible = page == Constants.Page.HOME and not _view.profiles.is_empty()
	add_button.visible = page == Constants.Page.HOME and not _view.profiles.is_empty()
	bottom_navigation.present(page)
	mascot.tracking_enabled = page == Constants.Page.HOME and not _modal_active
	if page == Constants.Page.ROUTING:
		routing_page.open()
	elif page == Constants.Page.LOGS:
		_request_journal()
		_queue_log_follow()


func set_modal_active(active: bool) -> void:
	_modal_active = active
	page_scroll.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if active else Control.FOCUS_BEHAVIOR_INHERITED
	bottom_navigation.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if active else Control.FOCUS_BEHAVIOR_INHERITED
	mascot.tracking_enabled = pages.current_tab == Constants.Page.HOME and not active


func show_notice(message: String, kind: Constants.AlertKind = Constants.AlertKind.ERROR) -> void:
	alert.present(message, kind)


func finish_logs_export(message: String, kind: Constants.AlertKind = Constants.AlertKind.ERROR) -> void:
	_export_content = ""
	_exporting = false
	log_export.disabled = log_text.get_parsed_text().is_empty()
	if not message.is_empty():
		show_notice(message, kind)


func present(next: VpnView) -> void:
	if next.log_revision != _view.log_revision and next.logs.is_empty():
		_journal_entries.clear()
		_journal_loaded = false
		_journal_cursor = 0
		_journal_has_more = false
	_view = next
	var status_message: String = ""
	var kind: Constants.AlertKind = Constants.AlertKind.ERROR
	var link_failed: bool = not next.synchronized and not next.sync_message.is_empty()
	if link_failed:
		status_message = next.sync_message
		kind = Constants.AlertKind.WARNING
	elif next.snapshot.state == Constants.ConnectionState.ERROR and next.snapshot.last_error != null:
		status_message = next.snapshot.last_error.message
	elif not next.journal_error.is_empty():
		status_message = next.journal_error
		kind = Constants.AlertKind.WARNING
	if status_message != _status_message:
		if not status_message.is_empty():
			show_notice(status_message, kind)
		elif alert.message_label.text == _status_message:
			alert.clear()
		_status_message = status_message
	section_routing.visible = next.routing.supported
	routing_page.present(next)
	var snapshot: ConnectionSnapshot = next.snapshot
	var has_profiles: bool = not next.profiles.is_empty()
	var show_picker: bool = pages.current_tab == Constants.Page.HOME and has_profiles
	profile_selection.visible = has_profiles
	_refresh_profiles()
	picker.disabled = snapshot.is_active() or not has_profiles
	power.disabled = not next.synchronized or snapshot.state == Constants.ConnectionState.DISCONNECTING
	profiles_import.disabled = not next.synchronized
	add_button.disabled = not next.synchronized
	log_clear.disabled = not next.synchronized
	power.theme_type_variation = &"DisconnectButton" if snapshot.is_active() else &"PowerButton"
	power.set_pressed_no_signal(snapshot.state == Constants.ConnectionState.CONNECTED)
	add_button.visible = show_picker
	mascot.present(snapshot.state)
	picker.visible = show_picker
	status_label.text = VpnPresentation.status(snapshot, has_profiles) if next.received else "Связь с VPN-службой…"
	if link_failed and next.received:
		status_label.text = "Последний статус: " + status_label.text
	status_label.visible = true
	power.text = VpnPresentation.action_text(snapshot, has_profiles) if next.received else "Подождите…"
	power.tooltip_text = VpnPresentation.action_tooltip(snapshot)
	detail.text = next.sync_message if link_failed else (VpnPresentation.detail(snapshot, has_profiles) if next.received else "")
	detail.visible = not detail.text.is_empty()
	rates.text = VpnPresentation.rates(snapshot.stats)
	totals.text = VpnPresentation.totals(snapshot.stats)
	session_time.text = VpnPresentation.duration(snapshot.stats)
	_collect_logs()
	_render_logs()
	if pages.current_tab == Constants.Page.LOGS and not _journal_loaded and not _journal_pending:
		_request_journal()


func present_local_logs(entries: Array[VpnLogEntry]) -> void:
	_local_logs = entries.duplicate()
	_collect_logs()
	_render_logs()


func present_journal(page: JournalPage) -> void:
	var source: String = Constants.LOG_SOURCES[log_source.selected - 1] if log_source.selected > 0 else ""
	if page.query.search != log_search.text or page.query.source != source:
		return
	_journal_pending = false
	_journal_loaded = true
	if page.query.before_id == 0:
		_journal_entries.clear()
	_journal_entries.append_array(page.entries)
	_journal_cursor = page.next_before_id
	_journal_has_more = page.has_more
	_collect_logs()
	_render_logs()


func finish_journal_query(message: String) -> void:
	_journal_pending = false
	if not message.is_empty():
		show_notice(message)

# --- Private ---

func _request_journal(older: bool = false) -> void:
	if not _view.synchronized or _view.log_revision == 0:
		return
	var source: String = Constants.LOG_SOURCES[log_source.selected - 1] if log_source.selected > 0 else ""
	if _journal_pending and _journal_query != null and _journal_query.search == log_search.text and _journal_query.source == source:
		return
	if older and (not _journal_has_more or _journal_cursor == 0):
		return
	var query: JournalQuery = JournalQuery.new()
	query.search = log_search.text
	query.source = source
	query.before_id = _journal_cursor if older else 0
	_journal_query = query
	_journal_pending = true
	journal_requested.emit(query)


func _refresh_profiles() -> void:
	var signature: String = VpnPresentation.profile_signature(_view, SD.selected_profile_id)
	if signature == _signature:
		return
	_signature = signature
	picker.clear()
	for child: Node in profile_rows.get_children():
		profile_rows.remove_child(child)
		child.queue_free()
	profiles_empty.visible = _view.profiles.is_empty()
	profiles_empty.text = "Пока нет профилей. Добавьте JSON-конфигурацию." if _view.received else "Ожидаем список профилей от VPN-службы…"
	if _view.profiles.is_empty():
		picker.add_item("Нет профилей")
	for index: int in _view.profiles.size():
		var profile: ProfileInfo = _view.profiles[index]
		var selected: bool = profile.id == SD.selected_profile_id
		picker.add_item(profile.name)
		if selected:
			picker.select(index)
		var row: ProfileRow = PROFILE_ROW.instantiate() as ProfileRow
		row.selected.connect(_on_row_selected)
		row.delete_requested.connect(_on_profile_delete_requested)
		profile_rows.add_child(row)
		row.configure(profile, selected, profile.id == _view.snapshot.active_profile_id and _view.snapshot.state == Constants.ConnectionState.CONNECTED, not _view.synchronized or _view.snapshot.is_active())


func _render_logs() -> void:
	var source: String = Constants.LOG_SOURCES[log_source.selected - 1] if log_source.selected > 0 else ""
	var entries: Array[VpnLogEntry] = LogFilter.select(_displayed_logs, log_search.text, source)
	var lines: PackedStringArray = []
	for entry: VpnLogEntry in entries:
		lines.append(entry.line())
	var signature: String = "\n".join(lines)
	log_export.disabled = _exporting or signature.is_empty()
	log_copy.disabled = signature.is_empty()
	if _log_signature == signature:
		return
	_log_signature = signature
	log_text.clear()
	for index: int in entries.size():
		var entry: VpnLogEntry = entries[index]
		var color_name: String = "log_" + Constants.LOG_SOURCES[entry.source].to_lower()
		if entry.level in ["WARN", "ERROR"]:
			color_name = "log_" + entry.level.to_lower()
		log_text.push_color(log_text.get_theme_color(color_name, "App"))
		# add_text, not append_text/BBCode: profile names remain literal text.
		log_text.add_text(("\n" if index > 0 else "") + entry.line())
		log_text.pop()
	_queue_log_follow()


func _queue_log_follow() -> void:
	if _log_follow_queued or pages.current_tab != Constants.Page.LOGS or not log_follow.button_pressed:
		return
	_log_follow_queued = true
	# RichTextLabel and the shared page container settle their height in stages.
	await get_tree().process_frame
	await get_tree().process_frame
	_log_follow_queued = false
	if pages.current_tab == Constants.Page.LOGS and log_follow.button_pressed:
		var bar: VScrollBar = page_scroll.get_v_scroll_bar()
		page_scroll.scroll_vertical = ceili(bar.max_value - bar.page)


func _collect_logs() -> void:
	_displayed_logs = []
	var ids: Dictionary[int, bool] = {}
	var available: Array[VpnLogEntry] = _journal_entries.duplicate()
	available.append_array(_view.logs)
	for entry: VpnLogEntry in available:
		if entry.id > 0 and ids.has(entry.id):
			continue
		if entry.id > 0:
			ids[entry.id] = true
		_displayed_logs.append(entry)
	var persisted: Dictionary[String, bool] = {}
	for entry: VpnLogEntry in _displayed_logs:
		if not entry.client_id.is_empty():
			persisted[entry.client_id] = true
	for entry: VpnLogEntry in _local_logs:
		if entry.client_id.is_empty() or not persisted.has(entry.client_id):
			_displayed_logs.append(entry)

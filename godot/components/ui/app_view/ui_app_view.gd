class_name AppView extends CanvasLayer

# --- Constants ---

const PROFILE_ROW: PackedScene = preload("res://components/ui/profile_row/ui_profile_row.tscn")
const IMPORT_DIALOG: PackedScene = preload("res://components/ui/import_dialog/ui_import_dialog.tscn")
const CONFIRM_DIALOG: PackedScene = preload("res://components/ui/confirm_dialog/ui_confirm_dialog.tscn")
const MASCOT_CLICK: AudioStream = preload("res://assets/audio/mascot/click_001.ogg")

# --- @onready ---

@onready var root: PanelContainer = %Root
@onready var dialog_manager: DialogManager = %DialogManager
@onready var audio: BaseAudioManager = %Audio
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
@onready var loading_label: Label = %LoadingLabel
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
@onready var journal_advanced_toggle: Button = %JournalAdvancedToggle
@onready var journal_advanced: HFlowContainer = %JournalAdvanced
@onready var journal_level: OptionButton = %JournalLevel
@onready var journal_component: LineEdit = %JournalComponent
@onready var journal_backend_run: LineEdit = %JournalBackendRun
@onready var journal_session: LineEdit = %JournalSession
@onready var journal_from: LineEdit = %JournalFrom
@onready var journal_until: LineEdit = %JournalUntil
@onready var journal_page_size: OptionButton = %JournalPageSize
@onready var journal_newer: Button = %JournalNewer
@onready var journal_older: Button = %JournalOlder
@onready var journal_page_number: Label = %JournalPageNumber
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
var _displayed_logs: Array[JournalEntry] = []
var _local_journal_entries: Array[JournalEntry] = []
var _log_signature: String = ""
var _navigation: Array[Button] = []
var layout_mode: Constants.Layout = Constants.Layout.DESKTOP
var _modal_active: bool = false
var _log_follow_queued: bool = false
var _export_content: String = ""
var _exporting: bool = false
var _status_message: String = ""
var _journal_entries: Array[JournalEntry] = []
var _journal_unsaved: Array[JournalEntry] = []
var _journal_pending: bool = false
var _journal_query: JournalQuery
var _journal_request_revision: int = -1
var _journal_request_instance: String = ""
var _journal_request_reset: int = 0
var _journal_pages: Array[int] = [0]
var _journal_cursor: int = 0
var _journal_has_more: bool = false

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
	get_window().go_back_requested.connect(_on_go_back_requested)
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
	routing_page.settings_requested.connect(SB.routing_requested.emit)
	routing_page.catalog_requested.connect(SB.app_catalog_requested.emit)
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
	for source: String in Constants.JOURNAL_SOURCES:
		log_source.add_item("Источник: " + source)
	for level: String in ["Уровень: все", "DEBUG", "INFO", "WARN", "ERROR"]:
		journal_level.add_item(level)
	for count: int in [50, 100, 250, 500]:
		journal_page_size.add_item("%d на страницу" % count, count)
	journal_page_size.select(1)
	journal_advanced_toggle.toggled.connect(journal_advanced.set_visible)
	for filter: LineEdit in [journal_component, journal_backend_run, journal_session, journal_from, journal_until]:
		filter.text_changed.connect(_on_log_search)
	journal_level.item_selected.connect(_on_log_filter)
	journal_page_size.item_selected.connect(_on_log_filter)
	journal_newer.pressed.connect(_on_journal_newer)
	journal_older.pressed.connect(_on_journal_older)
	log_search.text_changed.connect(_on_log_search)
	log_source.item_selected.connect(_on_log_filter)
	log_follow.toggled.connect(_on_log_follow)
	page_scroll.gui_input.connect(_on_log_scroll_input)
	page_scroll.get_v_scroll_bar().gui_input.connect(_on_log_scroll_input)
	page_scroll.get_v_scroll_bar().changed.connect(_queue_log_follow)
	page_scroll.scroll_started.connect(_on_log_scroll_started)
	log_copy.pressed.connect(_on_log_copy)
	log_export.pressed.connect(_on_log_export)
	log_clear.pressed.connect(_on_log_clear)
	export_dialog.file_selected.connect(_on_logs_file_selected)
	export_dialog.canceled.connect(_on_logs_export_canceled)
	about_version.text = "Версия " + Constants.VERSION
	audio.register_sfx(0, MASCOT_CLICK)
	SB.vpn_state_changed.connect(present)
	SB.operation_finished.connect(show_notice)
	SB.app_notice_requested.connect(show_notice)
	SB.journal_local_entries_changed.connect(_on_journal_local_entries_changed)
	SB.journal_save_finished.connect(finish_journal_save)
	SB.journal_received.connect(present_journal)
	SB.journal_query_failed.connect(finish_journal_query)
	SB.journal_export_ready.connect(present_journal_export)
	SB.app_catalog_changed.connect(_on_app_catalog_changed)
	SB.routing_saved.connect(routing_page.finish_save)
	SD.appearance_changed.connect(apply_appearance)
	apply_appearance()
	present(VpnControl.view)
	_on_journal_local_entries_changed()
	_on_app_catalog_changed()


# --- Handlers ---

func _on_go_back_requested() -> void:
	SB.app_close_requested.emit()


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
	loading_label.custom_minimum_size.y = power.custom_minimum_size.y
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
	if SD.mascot_sound:
		audio.play_sfx(0, 0.03, 0.25)


func _on_scroll_reset_requested() -> void:
	page_scroll.scroll_vertical = 0


func _on_page_selected(index: int) -> void:
	show_page(index as Constants.Page)


func _on_import_requested() -> void:
	SB.journal_ui_event.emit("PROFILES", "Открыта форма импорта")
	set_modal_active(true)
	await dialog_manager.open_dialog(IMPORT_DIALOG, {})
	set_modal_active(false)


func _on_power_pressed() -> void:
	power.set_pressed_no_signal(_view.snapshot.state == Constants.ConnectionState.CONNECTED)
	if _view.snapshot.is_active():
		SB.disconnection_requested.emit()
	elif _view.profiles.is_empty():
		_on_import_requested()
	else:
		show_notice("")
		SB.connection_requested.emit(SD.selected_profile_id)


func _on_profile_selected(index: int) -> void:
	SD.select_profile(_view.profiles[index].id)
	_signature = ""
	present(_view)


func _on_row_selected(profile_id: String) -> void:
	SD.select_profile(profile_id)
	_signature = ""
	present(_view)


func _on_profile_delete_requested(profile_id: String) -> void:
	set_modal_active(true)
	var result: Dictionary = await dialog_manager.open_dialog(CONFIRM_DIALOG, {})
	set_modal_active(false)
	if result.get("confirmed", false):
		SB.profile_delete_requested.emit(profile_id)


func _on_app_catalog_changed() -> void:
	routing_page.present_catalog(VpnControl.apps, VpnControl.apps_received, VpnControl.apps_loading, VpnControl.apps_message)


func _on_journal_local_entries_changed() -> void:
	present_local_journal_entries(VpnControl.local_journal_entries)


func _on_theme_selected(index: int) -> void:
	SB.journal_ui_event.emit("APPEARANCE", "Выбрана тема: " + theme_picker.get_item_text(index))
	SD.set_theme_mode(index as Constants.ThemeMode)


func _on_log_search(_text: String) -> void:
	_on_log_filter(0)


func _on_log_filter(_index: int) -> void:
	_journal_pages.assign([0])
	_journal_has_more = false
	_update_journal_buttons()
	_request_journal()
	_collect_logs()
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


func _on_journal_newer() -> void:
	_journal_pages.pop_back()
	page_scroll.scroll_vertical = 0
	_request_journal()


func _on_journal_older() -> void:
	_journal_pages.append(_journal_cursor)
	page_scroll.scroll_vertical = 0
	_request_journal()


func _on_log_copy() -> void:
	DisplayServer.clipboard_set(log_text.get_parsed_text())


func _on_log_export() -> void:
	if _exporting:
		return
	_exporting = true
	log_export.disabled = true
	if _view.synchronized and not _view.instance_id.is_empty():
		SB.journal_export_requested.emit(_journal_filters())
	else:
		present_journal_export(log_text.get_parsed_text(), "")


func _on_log_clear() -> void:
	SB.journal_clear_requested.emit()


func _on_logs_file_selected(path: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		finish_journal_save("Не удалось сохранить журнал в выбранный файл.")
		return
	file.store_string(_export_content)
	file.flush()
	var written: bool = file.get_error() == OK and file.get_length() == _export_content.to_utf8_buffer().size()
	file.close()
	if written:
		var saved: FileAccess = FileAccess.open(path, FileAccess.READ)
		written = saved != null and saved.get_as_text() == _export_content
	finish_journal_save("Журнал сохранён." if written else "Не удалось записать журнал полностью. Повторите сохранение.", Constants.AlertKind.SUCCESS if written else Constants.AlertKind.ERROR)


func _on_logs_export_canceled() -> void:
	finish_journal_save("")

# --- Public ---

func apply_appearance() -> void:
	root.theme = SD.current_theme()
	window_header.theme = root.theme
	bottom_navigation.theme = root.theme
	alert.theme = root.theme
	bottom_navigation.present(pages.current_tab as Constants.Page)
	export_dialog.theme = root.theme
	dialog_manager.dialog_root.theme = root.theme
	theme_picker.select(SD.theme_mode)
	var display_scale: float = SD.ui_scale * VpnControl.display_scale()
	get_window().content_scale_factor = display_scale
	get_window().min_size = Vector2i(Vector2(320, 480) * display_scale)
	_log_signature = ""
	_render_logs()
	_on_viewport_resized()


func show_page(page: Constants.Page) -> void:
	if pages.current_tab != page:
		SB.journal_ui_event.emit("NAVIGATION", "Открыт раздел: " + Constants.PAGE_NAMES[page])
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


func finish_journal_save(message: String, kind: Constants.AlertKind = Constants.AlertKind.ERROR) -> void:
	_export_content = ""
	_exporting = false
	_update_export_button()
	if not message.is_empty():
		show_notice(message, kind)


func present_journal_export(content: String, message: String) -> void:
	if not _exporting:
		return
	if not message.is_empty():
		finish_journal_save(message)
	elif content.is_empty():
		finish_journal_save("Нет записей для сохранения.", Constants.AlertKind.WARNING)
	elif OS.has_feature("android"):
		SB.journal_save_requested.emit(content)
	else:
		_export_content = content
		export_dialog.popup_centered()


func present(next: VpnView) -> void:
	if not next.synchronized:
		_journal_request_revision = -1
	if next.instance_id != _view.instance_id or next.journal_reset != _view.journal_reset:
		_journal_entries.clear()
		_journal_unsaved.clear()
		_journal_cursor = 0
		_journal_has_more = false
		_journal_pages.assign([0])
		_collect_logs()
		_render_logs()
	_view = next
	_update_journal_buttons()
	_update_export_button()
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
	var loading: bool = not next.received and not link_failed
	var mascot_state: Constants.ConnectionState = Constants.ConnectionState.ERROR if link_failed and not next.received else snapshot.state
	mascot.present(mascot_state, loading)
	picker.visible = show_picker
	status_label.text = VpnPresentation.status(next)
	status_label.visible = true
	power.visible = next.received
	loading_label.visible = loading
	power.text = VpnPresentation.action_text(snapshot, has_profiles)
	power.tooltip_text = VpnPresentation.action_tooltip(snapshot)
	detail.text = next.sync_message if link_failed else (VpnPresentation.detail(snapshot, has_profiles) if next.received else "")
	detail.visible = not detail.text.is_empty()
	rates.text = VpnPresentation.rates(snapshot.stats)
	totals.text = VpnPresentation.totals(snapshot.stats)
	session_time.text = VpnPresentation.duration(snapshot.stats)
	_refresh_journal()


func present_local_journal_entries(entries: Array[JournalEntry]) -> void:
	_local_journal_entries = entries.duplicate()
	_collect_logs()
	_render_logs()


func present_journal(page: JournalPage) -> void:
	if page.query != _journal_query:
		return
	_journal_pending = false
	if not _current_journal_request():
		_refresh_journal()
		return
	_journal_entries = page.entries
	_journal_unsaved = page.unsaved
	_journal_cursor = page.next_before_id
	_journal_has_more = page.has_more
	_update_journal_buttons()
	_collect_logs()
	_render_logs()
	_refresh_journal()


func finish_journal_query(query: JournalQuery, message: String) -> void:
	if query != _journal_query:
		return
	_journal_pending = false
	_journal_has_more = false
	_update_journal_buttons()
	if _current_journal_request() and not message.is_empty():
		show_notice(message)
	_refresh_journal()

# --- Private ---

func _request_journal() -> void:
	if not _view.synchronized or _view.journal_revision == 0 or _journal_pending:
		return
	var query: JournalQuery = _journal_filters()
	_journal_query = query
	_journal_request_revision = _view.journal_revision
	_journal_request_instance = _view.instance_id
	_journal_request_reset = _view.journal_reset
	_journal_pending = true
	_update_journal_buttons()
	SB.journal_requested.emit(query)


func _refresh_journal() -> void:
	if pages.current_tab == Constants.Page.LOGS and (not _current_journal_request() or (_journal_pages.back() == 0 and _journal_request_revision != _view.journal_revision)):
		_request_journal()


func _current_journal_request() -> bool:
	return _journal_query != null and _journal_query.parameters() == _journal_filters().parameters() and _journal_request_instance == _view.instance_id and _journal_request_reset == _view.journal_reset


func _selected_log_source() -> String:
	return Constants.JOURNAL_SOURCES[log_source.selected - 1] if log_source.selected > 0 else ""


func _journal_filters() -> JournalQuery:
	var query: JournalQuery = JournalQuery.new()
	query.search = log_search.text
	query.source = _selected_log_source()
	query.level = journal_level.get_item_text(journal_level.selected) if journal_level.selected > 0 else ""
	query.component = journal_component.text.strip_edges()
	query.backend_run_id = journal_backend_run.text.strip_edges()
	query.session_id = journal_session.text.strip_edges()
	query.from = journal_from.text.strip_edges()
	query.until = journal_until.text.strip_edges()
	query.before_id = _journal_pages.back()
	query.limit = journal_page_size.get_selected_id()
	return query


func _update_journal_buttons() -> void:
	var ready: bool = _view.synchronized and not _journal_pending
	journal_newer.disabled = not ready or _journal_pages.size() == 1
	journal_older.disabled = not ready or not _journal_has_more or _journal_cursor == 0
	journal_page_number.text = "Страница %d" % _journal_pages.size()


func _update_export_button() -> void:
	var live: bool = _view.synchronized and not _view.instance_id.is_empty()
	log_export.disabled = _exporting or (not live and log_text.get_parsed_text().is_empty())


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
	var query: JournalQuery = _journal_filters()
	var entries: Array[JournalEntry] = JournalFilter.select(_displayed_logs, query.search, query.source)
	var visible_entries: Array[JournalEntry] = []
	var lines: PackedStringArray = []
	for entry: JournalEntry in entries:
		if not query.level.is_empty() and entry.level != query.level:
			continue
		if not query.component.is_empty() and entry.component.to_lower() != query.component.to_lower():
			continue
		if not entry.backend_run_id.to_lower().begins_with(query.backend_run_id.to_lower()) or not entry.session_id.to_lower().begins_with(query.session_id.to_lower()):
			continue
		if entry.id == 0 and (not query.from.is_empty() or not query.until.is_empty()):
			continue
		visible_entries.append(entry)
	if _view.journal_revision > 0 and visible_entries.size() > query.limit:
		visible_entries = visible_entries.slice(-query.limit)
	for entry: JournalEntry in visible_entries:
		lines.append(entry.line())
	var signature: String = "\n".join(lines)
	log_copy.disabled = signature.is_empty()
	if _log_signature == signature:
		_update_export_button()
		return
	_log_signature = signature
	log_text.clear()
	for index: int in lines.size():
		var entry: JournalEntry = visible_entries[index]
		var color_name: String = "log_" + Constants.JOURNAL_SOURCES[entry.source].to_lower()
		if entry.level in ["WARN", "ERROR"]:
			color_name = "log_" + entry.level.to_lower()
		log_text.push_color(log_text.get_theme_color(color_name, "App"))
		# add_text, not append_text/BBCode: profile names remain literal text.
		log_text.add_text(("\n" if index > 0 else "") + lines[index])
		log_text.pop()
	_update_export_button()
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
		if bar.value == 0 and log_text.global_position.y + log_text.get_content_height() <= page_scroll.get_global_rect().end.y:
			return
		page_scroll.scroll_vertical = ceili(bar.max_value - bar.page)


func _collect_logs() -> void:
	_displayed_logs = []
	var ids: Dictionary[int, bool] = {}
	var available: Array[JournalEntry] = _journal_entries.duplicate()
	available.append_array(_journal_unsaved)
	for entry: JournalEntry in available:
		if entry.id > 0 and ids.has(entry.id):
			continue
		if entry.id > 0:
			ids[entry.id] = true
		_displayed_logs.append(entry)
	var persisted: Dictionary[String, bool] = {}
	for entry: JournalEntry in _displayed_logs:
		if not entry.client_id.is_empty():
			persisted[entry.client_id] = true
	if _journal_pages.back() != 0 or (_journal_query != null and _journal_entries.size() >= _journal_query.limit):
		return
	for entry: JournalEntry in _local_journal_entries:
		if not entry.submitted and not persisted.has(entry.client_id):
			_displayed_logs.append(entry)

class_name AppView extends CanvasLayer

# --- Constants ---

const PROFILE_ROW: PackedScene = preload("res://components/ui/profile_row/ui_profile_row.tscn")
const IMPORT_DIALOG: PackedScene = preload("res://components/ui/import_dialog/ui_import_dialog.tscn")
const CONFIRM_DIALOG: PackedScene = preload("res://components/ui/confirm_dialog/ui_confirm_dialog.tscn")
const JOURNAL_FILTER_DIALOG: PackedScene = preload("res://components/ui/journal_filter_dialog/ui_journal_filter_dialog.tscn")
const JOURNAL_EXPORT_DIALOG: PackedScene = preload("res://components/ui/journal_export_dialog/ui_journal_export_dialog.tscn")
const CONNECTION_CHECK_DIALOG: PackedScene = preload("res://components/ui/connection_check_dialog/ui_connection_check_dialog.tscn")
const APP_THEME: Theme = preload("res://components/ui/ui_kit/marantz_light.tres")
const JOURNAL_INLINE_FILTER_WIDTH: float = 900.0

# --- @onready ---

@onready var root: PanelContainer = %Root
@onready var background: ColorRect = %Background
@onready var dialog_manager: DialogManager = %DialogManager
@onready var audio: BaseAudioManager = %Audio
@onready var nav_home: KitNavButton = %HomeNav
@onready var nav_profiles: KitNavButton = %ProfilesNav
@onready var nav_logs: KitNavButton = %LogsNav
@onready var nav_settings: KitNavButton = %SettingsNav
@onready var navigation: BoxContainer = %Navigation
@onready var navigation_panel: PanelContainer = %NavigationPanel
@onready var workspace: VBoxContainer = %Workspace
@onready var pages: TabContainer = %Pages
@onready var page_header: HBoxContainer = %PageHeader
@onready var page_title: Label = %PageTitle
@onready var back: Button = %Back
@onready var home: KitHome = %Home
@onready var profiles_import: Button = %ProfilesImport
@onready var about_version: Label = %AboutVersion
@onready var alert: AppAlert = %Alert
@onready var toast_overlay: Control = %ToastOverlay
@onready var scale_field: KitSelectField = %ScaleField
@onready var theme_field: KitSelectField = %ThemeField
@onready var language_field: KitSelectField = %LanguageField
@onready var scale_picker: OptionButton = scale_field.select
@onready var theme_picker: OptionButton = theme_field.select
@onready var language_picker: OptionButton = language_field.select
@onready var profile_rows: VBoxContainer = %ProfileRows
@onready var profiles_empty: Label = %ProfilesEmpty
@onready var log_search: LineEdit = %LogSearch
@onready var log_search_row: BoxContainer = %SearchRow
@onready var log_filters: JournalFilterGroup = %LogFilters
@onready var log_filters_button: Button = %LogFiltersButton
@onready var log_follow: CheckBox = %LogFollow
@onready var log_panel: KitScrollPanel = %LogPanel
@onready var log_scroll: ScrollContainer = log_panel.viewport
@onready var log_text: RichTextLabel = %LogText
@onready var log_export: Button = %LogExport
@onready var log_clear: Button = %LogClear
@onready var export_dialog: FileDialog = %ExportLogsDialog
@onready var layout: BoxContainer = %Layout
@onready var page_scroll: ScrollContainer = %Content
@onready var scroll_lane: KitPageScroll = %ScrollLane
@onready var settings_sections: VBoxContainer = %SettingsSections
@onready var section_appearance: Button = %SectionAppearance
@onready var section_sound: Button = %SectionSound
@onready var sfx_toggle: KitSwitch = %SfxToggle
@onready var section_profiles: Button = %SectionProfiles
@onready var section_routing: Button = %SectionRouting
@onready var routing_page: RoutingPage = %RoutingPage
@onready var section_logs: Button = %SectionLogs
@onready var section_about: Button = %SectionAbout

# --- State ---

var _view: VpnView = VpnView.new()
var _signature: String = "initial"
var _displayed_logs: Array[JournalEntry] = []
var _local_journal_entries: Array[JournalEntry] = []
var _log_signature: String = ""
var _density: Constants.UiDensity = Constants.UiDensity.REGULAR
var _modal_active: bool = false
var _log_follow_queued: bool = false
var _export_content: String = ""
var _exporting: bool = false
var _export_to_clipboard: bool = false
var _status_message: String = ""
var _status_error_code: int
var _status_toast_code: int
var _connection_command_error: int
var _toast_animation: Tween
var _journal_entries: Array[JournalEntry] = []
var _journal_unsaved: Array[JournalEntry] = []
var _journal_pending: bool = false
var _journal_query: JournalQuery
var _journal_request_revision: int = -1
var _journal_request_instance: String = ""
var _journal_request_reset: int = 0
var _frame: StyleBoxEmpty = StyleBoxEmpty.new()

# --- Lifecycle ---

func _enter_tree() -> void:
	get_window().theme = APP_THEME


func _input(event: InputEvent) -> void:
	if _modal_active or pages.current_tab != Constants.Page.LOGS or not log_follow.button_pressed:
		return
	# Touch drags may be consumed by the selectable log text before gui_input
	# reaches its ScrollContainer. Stop following at the user's gesture boundary.
	if event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event as InputEventScreenDrag
		if not is_zero_approx(drag.relative.y) and log_scroll.get_global_rect().has_point(drag.position):
			_on_log_scroll_started()
	elif event is InputEventMouseButton:
		var mouse: InputEventMouseButton = event as InputEventMouseButton
		if log_scroll.get_global_rect().has_point(mouse.position):
			_on_log_scroll_input(event)
	elif event is InputEventPanGesture:
		var pan: InputEventPanGesture = event as InputEventPanGesture
		if not is_zero_approx(pan.delta.y) and log_scroll.get_global_rect().has_point(pan.position):
			_on_log_scroll_started()


func _ready() -> void:
	root.add_theme_stylebox_override("panel", _frame)
	get_window().go_back_requested.connect(_on_go_back_requested)
	get_window().content_scale_size = Vector2i.ZERO
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	get_viewport().size_changed.connect(_on_viewport_resized)
	root.resized.connect(_on_viewport_resized)
	alert.presentation_changed.connect(_on_notice_presented)
	workspace.item_rect_changed.connect(_position_toast)
	_position_toast.call_deferred()
	nav_home.pressed.connect(show_page.bind(Constants.Page.HOME))
	nav_profiles.pressed.connect(show_page.bind(Constants.Page.PROFILES))
	nav_logs.pressed.connect(show_page.bind(Constants.Page.LOGS))
	nav_settings.pressed.connect(show_page.bind(Constants.Page.SETTINGS))
	back.pressed.connect(show_page.bind(Constants.Page.SETTINGS))
	section_appearance.pressed.connect(show_page.bind(Constants.Page.APPEARANCE))
	section_sound.pressed.connect(show_page.bind(Constants.Page.SOUND))
	sfx_toggle.toggled.connect(_on_sfx_toggled)
	SD.sfx_mute_changed.connect(_on_sfx_mute_changed)
	_on_sfx_mute_changed(SD.sfx_muted)
	section_profiles.pressed.connect(show_page.bind(Constants.Page.PROFILES))
	section_routing.pressed.connect(show_page.bind(Constants.Page.ROUTING))
	routing_page.back_requested.connect(show_page.bind(Constants.Page.SETTINGS))
	routing_page.settings_requested.connect(SB.routing_requested.emit)
	routing_page.scroll_reset_requested.connect(_on_scroll_reset_requested)
	section_logs.pressed.connect(show_page.bind(Constants.Page.LOGS))
	section_about.pressed.connect(show_page.bind(Constants.Page.ABOUT))
	home.mascot_petted.connect(_on_mascot_petted)
	profiles_import.pressed.connect(_on_import_requested)
	home.import_requested.connect(_on_import_requested)
	home.connection_check_requested.connect(_on_connection_check_requested)
	home.power_requested.connect(_on_power_pressed)
	home.profile_selected.connect(_on_profile_selected)
	home.statistics_layout_changed.connect(_position_toast)
	for scale: float in Constants.UI_SCALES:
		scale_picker.add_item("%d %%" % roundi(scale * 100))
	scale_picker.item_selected.connect(_on_scale_selected)
	theme_picker.add_item("Системная", Constants.ThemeMode.SYSTEM)
	theme_picker.add_item("Светлая", Constants.ThemeMode.LIGHT)
	theme_picker.add_item("Тёмная", Constants.ThemeMode.DARK)
	theme_picker.item_selected.connect(_on_theme_selected)
	language_picker.add_item("Русский")
	language_picker.add_item("English")
	language_picker.select(SD.LANGUAGES.find(SD.language))
	language_picker.item_selected.connect(_on_language_selected)
	log_filters.changed.connect(_on_log_filter)
	log_filters_button.pressed.connect(_on_log_filters_requested)
	log_search.text_changed.connect(_on_log_filter.unbind(1))
	log_follow.toggled.connect(_on_log_follow)
	log_scroll.gui_input.connect(_on_log_scroll_input)
	log_scroll.get_v_scroll_bar().gui_input.connect(_on_log_scroll_input)
	log_scroll.get_v_scroll_bar().changed.connect(_queue_log_follow)
	log_scroll.scroll_started.connect(_on_log_scroll_started)
	log_export.pressed.connect(_on_log_export)
	log_clear.pressed.connect(_on_log_clear)
	export_dialog.file_selected.connect(_on_logs_file_selected)
	export_dialog.canceled.connect(_on_logs_export_canceled)
	about_version.text = tr("Версия %s") % Constants.VERSION
	for node: Node in find_children("*", "BaseButton", true, false):
		_connect_button_sfx(node as BaseButton)
	get_tree().node_added.connect(_on_button_added)
	SB.vpn_state_changed.connect(present)
	SB.operation_finished.connect(_on_operation_finished)
	SB.app_notice_requested.connect(show_notice)
	SB.journal_local_entries_changed.connect(_on_journal_local_entries_changed)
	SB.journal_save_finished.connect(finish_journal_save)
	SB.journal_received.connect(present_journal)
	SB.journal_query_failed.connect(finish_journal_query)
	SB.journal_export_ready.connect(present_journal_export)
	SB.routing_saved.connect(routing_page.finish_save)
	SD.appearance_changed.connect(apply_appearance)
	SD.language_changed.connect(_on_language_changed)
	apply_appearance()
	present(VpnControl.view)
	_on_journal_local_entries_changed()


# --- Handlers ---

func _on_go_back_requested() -> void:
	if pages.current_tab == Constants.Page.LOGS and dialog_manager.is_open:
		dialog_manager.close_dialog()
	elif pages.current_tab == Constants.Page.HOME:
		SB.app_close_requested.emit()
	elif back.visible:
		show_page(Constants.Page.SETTINGS)
	else:
		show_page(Constants.Page.HOME)


func _on_operation_finished(message: String, error_code: int, connection_command: bool) -> void:
	if connection_command:
		_connection_command_error = error_code
		home.present(_view, _connection_command_error)
	show_notice(message, Constants.AlertKind.ERROR, Constants.ErrorCode.NONE if connection_command else error_code)


func _on_notice_presented(active: bool) -> void:
	if _toast_animation != null:
		_toast_animation.kill()
		_toast_animation = null
	if not active:
		return
	_position_toast()
	_reveal_toast(0.0)
	_toast_animation = create_tween().set_trans(Tween.TRANS_CUBIC)
	_toast_animation.tween_method(_reveal_toast, 0.0, 1.0, 0.2).set_ease(Tween.EASE_OUT)
	_toast_animation.tween_interval(8.0)
	_toast_animation.tween_method(_reveal_toast, 1.0, 0.0, 0.16).set_ease(Tween.EASE_IN)
	_toast_animation.tween_callback(alert.clear)


func _on_viewport_resized() -> void:
	var window_width: float = get_viewport().get_visible_rect().size.x
	_density = Constants.density_for_width(window_width)
	var compact: bool = _density == Constants.UiDensity.COMPACT
	_frame.content_margin_left = 6.0 if compact else 0.0
	_frame.content_margin_right = _frame.content_margin_left
	_frame.content_margin_top = 6.0 if compact else 0.0
	_frame.content_margin_bottom = 10.0 if compact else 0.0
	layout.vertical = compact
	layout.add_theme_constant_override("separation", 8 if compact else 0)
	layout.move_child(navigation_panel, -1 if compact else 0)
	navigation_panel.theme_type_variation = &"KitBarePanel" if compact else &"KitSidebar"
	navigation_panel.custom_minimum_size.x = 0.0 if compact else clampf(window_width * 0.23, 154.0, 256.0)
	navigation.vertical = not compact
	nav_home.apply_density(_density)
	nav_settings.apply_density(_density)
	nav_profiles.visible = not compact
	nav_logs.visible = not compact
	KitControlSize.present_icon_action(profiles_import, compact)
	section_profiles.visible = compact
	section_logs.visible = compact
	log_filters.visible = not compact
	log_filters_button.visible = compact
	var stack_filters: bool = not compact and window_width < JOURNAL_INLINE_FILTER_WIDTH
	log_search_row.vertical = stack_filters
	log_filters.columns = 2 if stack_filters else 3
	log_export.text = "" if compact else "Экспорт"
	log_clear.text = "" if compact else "Очистить"
	for action: Button in [log_export, log_clear]:
		action.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
		action.expand_icon = compact
		action.tooltip_text = action.accessibility_name if compact else ""
	page_scroll.theme_type_variation = &"" if compact else &"KitDesktopPage"
	scroll_lane.apply_density(_density)
	home.apply_density(_density)
	_present_navigation()
	_position_toast.call_deferred()


func _on_mascot_petted() -> void:
	audio.play_sfx(Constants.Sfx.MASCOT, 0.04, 0.38)


func _on_button_added(node: Node) -> void:
	if node is BaseButton and is_ancestor_of(node):
		_connect_button_sfx(node as BaseButton)


func _on_switch_toggled(enabled: bool) -> void:
	audio.play_sfx(Constants.Sfx.SWITCH_ON if enabled else Constants.Sfx.SWITCH_OFF, 0.02, 0.40)


func _on_sfx_toggled(enabled: bool) -> void:
	SD.set_sfx_muted(not enabled)


func _on_sfx_mute_changed(muted: bool) -> void:
	audio.set_sfx_muted(muted)
	sfx_toggle.set_pressed_no_signal(not muted)
	sfx_toggle.queue_redraw()


func _on_scroll_reset_requested() -> void:
	page_scroll.scroll_vertical = 0


func _on_import_requested() -> void:
	SB.journal_ui_event.emit("profile_import_opened", "PROFILES", "Profile import opened")
	set_modal_active(true)
	await dialog_manager.open_dialog(IMPORT_DIALOG, {})
	set_modal_active(false)


func _on_connection_check_requested() -> void:
	var profile_id: String = _view.snapshot.active_profile_id if _view.snapshot.is_active() else SD.selected_profile_id
	var host: String = ""
	for profile: ProfileInfo in _view.profiles:
		if profile.id == profile_id:
			host = profile.server_host()
			break
	set_modal_active(true)
	await dialog_manager.open_dialog(CONNECTION_CHECK_DIALOG, {"view": _view, "host": host})
	set_modal_active(false)


func _on_power_pressed() -> void:
	home.present(_view, _connection_command_error)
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


func _on_profile_edit_requested(profile: ProfileInfo) -> void:
	set_modal_active(true)
	await dialog_manager.open_dialog(IMPORT_DIALOG, {"profile": profile})
	set_modal_active(false)


func _on_profile_delete_requested(profile_id: String) -> void:
	set_modal_active(true)
	var result: Dictionary = await dialog_manager.open_dialog(CONFIRM_DIALOG, {})
	set_modal_active(false)
	if result.get("confirmed", false):
		SB.profile_delete_requested.emit(profile_id)


func _on_journal_local_entries_changed() -> void:
	present_local_journal_entries(VpnControl.local_journal_entries)


func _on_scale_selected(index: int) -> void:
	SD.set_ui_scale(Constants.UI_SCALES[index])


func _on_theme_selected(index: int) -> void:
	SD.set_theme_mode(theme_picker.get_item_id(index) as Constants.ThemeMode)


func _on_language_selected(index: int) -> void:
	SD.set_language(SD.LANGUAGES[index])


func _on_language_changed() -> void:
	language_picker.select(SD.LANGUAGES.find(SD.language))
	about_version.text = tr("Версия %s") % Constants.VERSION
	_present_navigation()
	_log_signature = ""
	_render_logs()
	present(_view)


func _on_log_filters_requested() -> void:
	set_modal_active(true)
	var result: Dictionary = await dialog_manager.open_dialog(JOURNAL_FILTER_DIALOG, {"filters": log_filters.filters()})
	set_modal_active(false)
	var query: JournalQuery = result.get("filters") as JournalQuery
	if query != null:
		log_filters.present(query)
		_on_log_filter()


func _on_log_filter() -> void:
	_request_journal()
	_collect_logs()
	_render_logs()


func _on_log_follow(enabled: bool) -> void:
	if enabled:
		_queue_log_follow()


func _on_log_scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse: InputEventMouseButton = event as InputEventMouseButton
		var bar: VScrollBar = log_scroll.get_v_scroll_bar()
		if mouse.pressed and (mouse.button_index == MOUSE_BUTTON_WHEEL_UP or (mouse.button_index == MOUSE_BUTTON_LEFT and bar.visible and bar.get_global_rect().has_point(mouse.global_position))):
			_on_log_scroll_started()
	elif event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if key.pressed and key.keycode in [KEY_UP, KEY_PAGEUP, KEY_HOME]:
			_on_log_scroll_started()


func _on_log_scroll_started() -> void:
	if pages.current_tab == Constants.Page.LOGS:
		log_follow.set_pressed_no_signal(false)


func _on_log_export() -> void:
	if log_export.disabled:
		return
	set_modal_active(true)
	var result: Dictionary = await dialog_manager.open_dialog(JOURNAL_EXPORT_DIALOG, {})
	set_modal_active(false)
	if not result.has("period"):
		return
	_exporting = true
	_export_to_clipboard = result["clipboard"]
	_update_export_button()
	SB.journal_export_requested.emit(result["period"] as Constants.JournalExportPeriod)


func _on_log_clear() -> void:
	SB.journal_clear_requested.emit()


func _on_logs_file_selected(path: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		VpnControl.record_journal_save_error("journal_export_open_output_failed", error_string(FileAccess.get_open_error()))
		finish_journal_save("Не удалось сохранить логи в выбранный файл.")
		return
	file.store_string(_export_content)
	var write_error: Error = file.get_error()
	file.flush()
	var flush_error: Error = file.get_error()
	var bytes_written: int = file.get_length()
	var bytes_expected: int = _export_content.to_utf8_buffer().size()
	file.close()
	var written: bool = write_error == OK and flush_error == OK and bytes_written == bytes_expected
	if not written:
		VpnControl.record_journal_save_error("journal_export_write_failed", "Write: %s; flush: %s; expected %d bytes, file contains %d bytes" % [
			error_string(write_error), error_string(flush_error), bytes_expected, bytes_written,
		])
	if written:
		var saved: FileAccess = FileAccess.open(path, FileAccess.READ)
		if saved == null:
			written = false
			VpnControl.record_journal_save_error("journal_export_open_input_failed", error_string(FileAccess.get_open_error()))
		else:
			written = saved.get_as_text() == _export_content
			if not written:
				VpnControl.record_journal_save_error("journal_export_verify_failed", "The saved document differs from the exported text; read: %s" % error_string(saved.get_error()))
	finish_journal_save("Логи сохранены." if written else "Не удалось записать логи полностью. Повторите сохранение.", Constants.AlertKind.SUCCESS if written else Constants.AlertKind.ERROR)


func _on_logs_export_canceled() -> void:
	finish_journal_save("")

# --- Public ---

func apply_appearance() -> void:
	var next_theme: Theme = SD.current_theme()
	if root.theme != next_theme:
		root.theme = next_theme
		toast_overlay.theme = next_theme
		background.color = next_theme.get_color("background", "App")
		export_dialog.theme = next_theme
		dialog_manager.dialog_root.theme = next_theme
	scale_picker.select(Constants.UI_SCALES.find(SD.ui_scale))
	theme_picker.select(theme_picker.get_item_index(SD.theme_mode))
	home.present(_view, _connection_command_error)
	var display_scale: float = SD.ui_scale * VpnControl.display_scale()
	get_window().content_scale_factor = display_scale
	get_window().min_size = Vector2i(Vector2(320, 480) * display_scale)
	_log_signature = ""
	_render_logs()
	_on_viewport_resized()


func show_page(page: Constants.Page) -> void:
	if pages.current_tab != page:
		var page_name: String = Constants.Page.keys()[page]
		SB.journal_ui_event.emit("page_" + page_name.to_lower(), "NAVIGATION", "Opened " + page_name.capitalize())
		page_scroll.scroll_vertical = 0
	pages.current_tab = page
	_present_navigation()
	_position_toast.call_deferred()
	if page == Constants.Page.ROUTING:
		routing_page.open()
	elif page == Constants.Page.LOGS:
		_request_journal()
		_queue_log_follow()


func set_modal_active(active: bool) -> void:
	_modal_active = active
	page_scroll.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if active else Control.FOCUS_BEHAVIOR_INHERITED
	navigation.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if active else Control.FOCUS_BEHAVIOR_INHERITED
	home.set_tracking(pages.current_tab == Constants.Page.HOME and not active)


func show_notice(message: String, kind: Constants.AlertKind = Constants.AlertKind.ERROR, error_code: int = Constants.ErrorCode.NONE) -> void:
	alert.present(message, kind, true, error_code)


func finish_journal_save(message: String, kind: Constants.AlertKind = Constants.AlertKind.ERROR) -> void:
	_export_content = ""
	_exporting = false
	_export_to_clipboard = false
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
	elif _export_to_clipboard:
		DisplayServer.clipboard_set(content)
		finish_journal_save("Логи скопированы.", Constants.AlertKind.SUCCESS)
	else:
		var filename: String = "tungo-%s-%s.log" % [Constants.VERSION, Time.get_date_string_from_system()]
		if OS.has_feature("android"):
			SB.journal_save_requested.emit(content, filename)
		else:
			_export_content = content
			export_dialog.current_file = filename
			export_dialog.popup_centered()


func present(next: VpnView) -> void:
	if not next.synchronized:
		_journal_request_revision = -1
	if next.instance_id != _view.instance_id or next.journal_reset != _view.journal_reset:
		_journal_entries.clear()
		_journal_unsaved.clear()
		_collect_logs()
		_render_logs()
	if not next.synchronized or not _view.synchronized or next.instance_id != _view.instance_id \
			or next.snapshot.state != _view.snapshot.state or next.snapshot.session_id != _view.snapshot.session_id:
		_connection_command_error = Constants.ErrorCode.NONE
	_view = next
	_update_export_button()
	var status_message: String = ""
	var status_error_code: int = VpnPresentation.connection_error_code(next)
	var toast_code: int = Constants.ErrorCode.NONE
	var kind: Constants.AlertKind = Constants.AlertKind.ERROR
	var link_failed: bool = not next.synchronized and not next.sync_message.is_empty()
	if link_failed:
		status_message = next.sync_message
		kind = Constants.AlertKind.WARNING
	elif next.snapshot.state == Constants.ConnectionState.ERROR:
		status_message = VpnPresentation.error_message(status_error_code)
	elif next.journal_error != null:
		status_error_code = next.journal_error.code
		toast_code = status_error_code
		status_message = VpnPresentation.error_message(status_error_code)
		kind = Constants.AlertKind.WARNING
	if status_message != _status_message or status_error_code != _status_error_code:
		if not status_message.is_empty():
			show_notice(status_message, kind, toast_code)
		elif alert.message_label.text == _status_message and alert.error_code == _status_toast_code:
			alert.clear()
		_status_message = status_message
		_status_error_code = status_error_code
		_status_toast_code = toast_code
	routing_page.present(next)
	_refresh_profiles()
	profiles_import.disabled = not next.synchronized
	log_clear.disabled = not next.synchronized
	home.present(next, _connection_command_error)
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
	_collect_logs()
	_render_logs()
	_refresh_journal()


func finish_journal_query(query: JournalQuery, message: String) -> void:
	if query != _journal_query:
		return
	_journal_pending = false
	if _current_journal_request() and not message.is_empty():
		show_notice(message)
	_refresh_journal()

# --- Private ---

func _connect_button_sfx(button: BaseButton) -> void:
	if button is KitSwitch:
		if not button.toggled.is_connected(_on_switch_toggled):
			button.toggled.connect(_on_switch_toggled)
		return
	var effect: Callable = audio.play_sfx.bind(Constants.Sfx.BUTTON, 0.03, 0.26)
	if button == home.power:
		effect = audio.play_sfx.bind(Constants.Sfx.POWER_BUTTON, 0.02, 0.55)
	if not button.pressed.is_connected(effect):
		button.pressed.connect(effect)

func _position_toast() -> void:
	var compact: bool = _density == Constants.UiDensity.COMPACT
	var in_workspace: bool = compact or pages.current_tab == Constants.Page.HOME
	var area: Rect2 = workspace.get_global_rect() if in_workspace else get_viewport().get_visible_rect()
	toast_overlay.position = area.position
	toast_overlay.size = area.size
	var inset: float = 8.0 if compact else 16.0
	var width: float = clampf(area.size.x - 2.0 * inset, 0.0, 520.0)
	alert.offset_left = -(area.size.x + width) * 0.5
	alert.offset_right = alert.offset_left + width
	_reveal_toast(alert.modulate.a)


func _reveal_toast(progress: float) -> void:
	alert.modulate.a = progress
	var height: float = alert.get_combined_minimum_size().y
	var inset: float = 12.0 if _density == Constants.UiDensity.COMPACT else 16.0
	var bottom: float = toast_overlay.size.y - inset
	if pages.current_tab == Constants.Page.HOME:
		bottom = minf(bottom, home.statistics_bounds().position.y - toast_overlay.position.y - 12.0)
	alert.offset_bottom = bottom - toast_overlay.size.y + lerpf(8.0, 0.0, progress)
	alert.offset_top = alert.offset_bottom - height


func _present_navigation() -> void:
	var page: Constants.Page = pages.current_tab as Constants.Page
	var is_home: bool = page == Constants.Page.HOME
	var compact: bool = _density == Constants.UiDensity.COMPACT
	var nested: bool = page in [Constants.Page.ABOUT, Constants.Page.APPEARANCE, Constants.Page.ROUTING, Constants.Page.SOUND] or (compact and page in [Constants.Page.PROFILES, Constants.Page.LOGS])
	nav_home.set_current(is_home)
	nav_profiles.set_current(page == Constants.Page.PROFILES and not compact)
	nav_logs.set_current(page == Constants.Page.LOGS and not compact)
	nav_settings.set_current(page == Constants.Page.SETTINGS or nested)
	page_header.visible = not is_home and page != Constants.Page.ROUTING
	back.visible = nested and page != Constants.Page.ROUTING
	page_title.text = Constants.PAGE_NAMES[page]
	profiles_import.visible = page == Constants.Page.PROFILES
	scroll_lane.set_enabled(page != Constants.Page.LOGS and (not is_home or not compact))
	home.set_tracking(is_home and not _modal_active)


func _request_journal() -> void:
	if not _view.synchronized or _view.journal_revision == 0 or _journal_pending:
		return
	var query: JournalQuery = _journal_filters()
	_journal_query = query
	_journal_request_revision = _view.journal_revision
	_journal_request_instance = _view.instance_id
	_journal_request_reset = _view.journal_reset
	_journal_pending = true
	SB.journal_requested.emit(query)


func _refresh_journal() -> void:
	if pages.current_tab == Constants.Page.LOGS and (not _current_journal_request() or _journal_request_revision != _view.journal_revision):
		_request_journal()


func _current_journal_request() -> bool:
	return _journal_query != null and _journal_query.parameters() == _journal_filters().parameters() and _journal_request_instance == _view.instance_id and _journal_request_reset == _view.journal_reset


func _journal_filters() -> JournalQuery:
	var query: JournalQuery = log_filters.filters()
	query.search = log_search.text
	return query


func _update_export_button() -> void:
	var live: bool = _view.synchronized and not _view.instance_id.is_empty()
	log_export.disabled = _exporting or not live


func _refresh_profiles() -> void:
	var signature: String = VpnPresentation.profile_signature(_view, SD.selected_profile_id)
	if signature == _signature:
		return
	_signature = signature
	for child: Node in profile_rows.get_children():
		profile_rows.remove_child(child)
		child.queue_free()
	profiles_empty.visible = _view.profiles.is_empty()
	profiles_empty.text = "Пока нет профилей. Добавьте JSON-конфигурацию." if _view.received else "Ожидаем список профилей от VPN-службы…"
	var selected_index: int = -1
	for index: int in _view.profiles.size():
		var profile: ProfileInfo = _view.profiles[index]
		var selected: bool = profile.id == SD.selected_profile_id
		if selected:
			selected_index = index
		var row: ProfileRow = PROFILE_ROW.instantiate() as ProfileRow
		row.edit_requested.connect(_on_profile_edit_requested)
		row.delete_requested.connect(_on_profile_delete_requested)
		profile_rows.add_child(row)
		row.configure(profile, not _view.synchronized or (_view.snapshot.is_active() and profile.id == _view.snapshot.active_profile_id))

	home.present_profiles(_view.profiles, selected_index)


func _render_logs() -> void:
	var query: JournalQuery = _journal_filters()
	var visible_entries: Array[JournalEntry] = JournalFilter.select(_displayed_logs, query)
	var lines: PackedStringArray = []
	if _view.journal_revision > 0 and visible_entries.size() > query.limit:
		visible_entries = visible_entries.slice(-query.limit)
	for entry: JournalEntry in visible_entries:
		lines.append(entry.line())
	var signature: String = "\n".join(lines)
	if _log_signature == signature:
		_update_export_button()
		return
	_log_signature = signature
	log_text.clear()
	for index: int in lines.size():
		var entry: JournalEntry = visible_entries[index]
		log_text.push_color(log_text.get_theme_color(VpnPresentation.journal_color_name(entry), "App"))
		# add_text, not append_text/BBCode: profile names remain literal text.
		log_text.add_text(("\n" if index > 0 else "") + lines[index])
		log_text.pop()
	_update_export_button()
	_queue_log_follow()


func _queue_log_follow() -> void:
	if _log_follow_queued or pages.current_tab != Constants.Page.LOGS or not log_follow.button_pressed:
		return
	_log_follow_queued = true
	# Wait for the text and the inner scrollbar range to settle.
	await get_tree().process_frame
	await get_tree().process_frame
	_log_follow_queued = false
	if pages.current_tab == Constants.Page.LOGS and log_follow.button_pressed:
		var bar: VScrollBar = log_scroll.get_v_scroll_bar()
		log_scroll.scroll_vertical = maxi(0, ceili(bar.max_value - bar.page))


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
	if _journal_entries.size() >= log_filters.recent_count.get_selected_id():
		return
	for entry: JournalEntry in _local_journal_entries:
		if not entry.submitted and not persisted.has(entry.client_id):
			_displayed_logs.append(entry)

class_name JournalScreen extends KitSection

# --- Constants ---

const JOURNAL_FILTER_DIALOG: PackedScene = preload("res://components/ui/journal_filter_dialog/ui_journal_filter_dialog.tscn")
const JOURNAL_EXPORT_DIALOG: PackedScene = preload("res://components/ui/journal_export_dialog/ui_journal_export_dialog.tscn")

# --- @onready ---

@onready var log_search: LineEdit = %LogSearch
@onready var log_filters_button: Button = %LogFiltersButton
@onready var log_follow: CheckBox = %LogFollow
@onready var log_panel: KitScrollPanel = %LogPanel
@onready var log_scroll: ScrollContainer = log_panel.viewport
@onready var log_text: RichTextLabel = %LogText
@onready var log_export: Button = %LogExport
@onready var log_copy: Button = %LogCopy
@onready var log_clear: Button = %LogClear
@onready var export_dialog: FileDialog = %ExportLogsDialog

# --- State ---

var dialog_manager: DialogManager
var _view: VpnView = VpnView.new()
var _displayed_logs: Array[JournalEntry] = []
var _local_journal_entries: Array[JournalEntry] = []
var _log_signature: String = ""
var _log_follow_queued: bool = false
var _export_content: String = ""
var _exporting: bool = false
var _export_to_clipboard: bool = false
var _journal_entries: Array[JournalEntry] = []
var _journal_unsaved: Array[JournalEntry] = []
var _journal_pending: bool = false
var _journal_query: JournalQuery
var _filters: JournalQuery = JournalQuery.new()
var _journal_request_revision: int = -1
var _journal_request_instance: String = ""
var _journal_request_reset: int = 0

# --- Lifecycle ---

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or dialog_manager.is_open or not log_follow.button_pressed:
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
	super._ready()
	log_filters_button.pressed.connect(_on_log_filters_requested)
	log_search.text_changed.connect(_on_log_filter.unbind(1))
	log_follow.toggled.connect(_on_log_follow)
	log_scroll.gui_input.connect(_on_log_scroll_input)
	log_scroll.get_v_scroll_bar().gui_input.connect(_on_log_scroll_input)
	log_scroll.get_v_scroll_bar().changed.connect(_queue_log_follow)
	log_scroll.scroll_started.connect(_on_log_scroll_started)
	log_export.pressed.connect(_on_log_export.bind(false))
	log_copy.pressed.connect(_on_log_export.bind(true))
	log_clear.pressed.connect(_on_log_clear)
	export_dialog.file_selected.connect(_on_logs_file_selected)
	export_dialog.canceled.connect(_on_logs_export_canceled)
	SB.journal_local_entries_changed.connect(_on_journal_local_entries_changed)
	SB.journal_save_finished.connect(_finish_journal_save)
	SB.journal_received.connect(_present_journal)
	SB.journal_query_failed.connect(_finish_journal_query)
	SB.journal_export_ready.connect(_present_journal_export)
	SD.language_changed.connect(_refresh_colors)
	_on_journal_local_entries_changed()

# --- Handlers ---

func _on_journal_local_entries_changed() -> void:
	_present_local_journal_entries(VpnControl.local_journal_entries)


func _on_log_filters_requested() -> void:
	if dialog_manager.is_open:
		return
	var result: Dictionary = await dialog_manager.open_dialog(JOURNAL_FILTER_DIALOG, {"filters": _filters})
	var query: JournalQuery = result.get("filters") as JournalQuery
	if query != null:
		_filters = query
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
	if is_visible_in_tree():
		log_follow.set_pressed_no_signal(false)


func _on_log_export(to_clipboard: bool) -> void:
	if log_export.disabled or (to_clipboard and log_copy.disabled) or dialog_manager.is_open:
		return
	var result: Dictionary = await dialog_manager.open_dialog(JOURNAL_EXPORT_DIALOG, {"clipboard": to_clipboard})
	if not result.has("period"):
		return
	_exporting = true
	_export_to_clipboard = to_clipboard
	_update_export_button()
	SB.journal_export_requested.emit(result["period"] as Constants.JournalExportPeriod)


func _on_log_clear() -> void:
	SB.journal_clear_requested.emit()


func _on_logs_file_selected(path: String) -> void:
	var destination: String = "destination=" + path
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		VpnControl.record_journal_save("journal_export_open_output_failed", destination + " · " + error_string(FileAccess.get_open_error()))
		_finish_journal_save("Не удалось сохранить логи в выбранный файл.")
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
		VpnControl.record_journal_save("journal_export_write_failed", destination + " · Write: %s; flush: %s; expected %d bytes, file contains %d bytes" % [
			error_string(write_error), error_string(flush_error), bytes_expected, bytes_written,
		])
	if written:
		var saved: FileAccess = FileAccess.open(path, FileAccess.READ)
		if saved == null:
			written = false
			VpnControl.record_journal_save("journal_export_open_input_failed", destination + " · " + error_string(FileAccess.get_open_error()))
		else:
			written = saved.get_as_text() == _export_content
			if not written:
				VpnControl.record_journal_save("journal_export_verify_failed", destination + " · The saved document differs from the exported text; read: %s" % error_string(saved.get_error()))
	if written:
		VpnControl.record_journal_save("journal_export_saved", destination)
	_finish_journal_save("Логи сохранены." if written else "Не удалось записать логи полностью. Повторите сохранение.", Constants.AlertKind.SUCCESS if written else Constants.AlertKind.ERROR)


func _on_logs_export_canceled() -> void:
	_finish_journal_save("")

# --- Public ---

func open() -> void:
	_request_journal()
	_queue_log_follow()

func apply_theme(next_theme: Theme) -> void:
	export_dialog.theme = next_theme
	_refresh_colors()

func apply_density(density: Constants.UiDensity) -> void:
	var compact: bool = density == Constants.UiDensity.COMPACT
	log_export.text = "" if compact else "Экспорт"
	log_copy.text = "" if compact else "Копировать"
	log_clear.text = "" if compact else "Очистить"
	for action: Button in [log_export, log_copy, log_clear]:
		action.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
		action.expand_icon = compact
		action.tooltip_text = action.accessibility_name if compact else ""

func present(next: VpnView) -> void:
	if not next.synchronized:
		_journal_request_revision = -1
	var reset: bool = next.instance_id != _view.instance_id or next.journal_reset != _view.journal_reset
	_view = next
	if reset:
		_journal_entries.clear()
		_journal_unsaved.clear()
		_collect_logs()
		_render_logs()
	_update_export_button()
	log_clear.disabled = not next.synchronized
	_refresh_journal()

# --- Private ---

func _refresh_colors() -> void:
	_log_signature = ""
	_render_logs()

func _finish_journal_save(message: String, kind: Constants.AlertKind = Constants.AlertKind.ERROR) -> void:
	_export_content = ""
	_exporting = false
	_export_to_clipboard = false
	_update_export_button()
	if not message.is_empty():
		SB.app_notice_requested.emit(message, kind)


func _present_journal_export(content: String, message: String) -> void:
	if not _exporting:
		return
	if not message.is_empty():
		_finish_journal_save(message)
	elif content.is_empty():
		_finish_journal_save("Нет записей для сохранения.", Constants.AlertKind.WARNING)
	elif _export_to_clipboard:
		DisplayServer.clipboard_set(content)
		_finish_journal_save("Логи скопированы.", Constants.AlertKind.SUCCESS)
	else:
		var filename: String = _export_filename()
		if OS.has_feature("android"):
			SB.journal_save_requested.emit(content, filename)
		else:
			_export_content = content
			export_dialog.current_file = filename
			export_dialog.popup_centered()


func _export_filename() -> String:
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var local_seconds: int = int(now_ms / 1000.0) + int(Time.get_time_zone_from_system()["bias"]) * 60
	var stamp: String = Time.get_datetime_string_from_unix_time(local_seconds).replace("T", "_").replace(":", "-")
	return "tungo-%s-%s.%03d.txt" % [Constants.VERSION, stamp, now_ms % 1000]


func _present_local_journal_entries(entries: Array[JournalEntry]) -> void:
	_local_journal_entries = entries.duplicate()
	_collect_logs()
	_render_logs()


func _present_journal(page: JournalPage) -> void:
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


func _finish_journal_query(query: JournalQuery, message: String) -> void:
	if query != _journal_query:
		return
	_journal_pending = false
	if _current_journal_request() and not message.is_empty():
		SB.app_notice_requested.emit(message, Constants.AlertKind.ERROR)
	_refresh_journal()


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
	if is_visible_in_tree() and (not _current_journal_request() or _journal_request_revision != _view.journal_revision):
		_request_journal()


func _current_journal_request() -> bool:
	return _journal_query != null and _journal_query.parameters() == _journal_filters().parameters() and _journal_request_instance == _view.instance_id and _journal_request_reset == _view.journal_reset


func _journal_filters() -> JournalQuery:
	var query: JournalQuery = JournalQuery.new()
	query.sources = _filters.sources
	query.levels = _filters.levels
	query.limit = _filters.limit
	query.period = _filters.period
	query.search = log_search.text
	return query


func _update_export_button() -> void:
	var live: bool = _view.synchronized and not _view.instance_id.is_empty()
	log_export.disabled = _exporting or not live
	log_copy.disabled = log_export.disabled or not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)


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
	if _log_follow_queued or not is_visible_in_tree() or not log_follow.button_pressed:
		return
	_log_follow_queued = true
	# Wait for the text and the inner scrollbar range to settle.
	await get_tree().process_frame
	await get_tree().process_frame
	_log_follow_queued = false
	if is_visible_in_tree() and log_follow.button_pressed:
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
	if _filters.period == Constants.JournalExportPeriod.LAST_SESSION:
		return # Only the backend knows the session boundaries.
	var persisted: Dictionary[String, bool] = {}
	for entry: JournalEntry in _displayed_logs:
		if not entry.client_id.is_empty():
			persisted[entry.client_id] = true
	var latest_page_full: bool = _journal_entries.size() >= _filters.limit
	for entry: JournalEntry in _local_journal_entries:
		var update_failure: bool = entry.component == "UPDATE" and entry.level == "WARN"
		if not persisted.has(entry.client_id) and (update_failure or (not latest_page_full and not entry.submitted)):
			_displayed_logs.append(entry)

class_name KitHome extends VBoxContainer

# --- Constants ---

const ERROR_TEXT: Color = Color("ff9c99")
const TRAFFIC_COLUMN_MIN_WIDTH: float = 200.0
const CONNECT_ICON: Texture2D = preload("res://assets/ui/icons/lucide/plug.svg")
const DISCONNECT_ICON: Texture2D = preload("res://assets/ui/icons/lucide/unplug.svg")
const ADD_ICON: Texture2D = preload("res://assets/ui/icons/lucide/plus.svg")

# --- Signals ---

signal import_requested
signal connection_check_requested
signal profile_selected(index: int)
signal power_requested
signal mascot_petted
signal statistics_layout_changed

# --- Exports ---

@export var classic_panel: bool = false

# --- @onready ---

@onready var profile: KitSelect = %Profile
@onready var home_header: HFlowContainer = %HomeHeader
@onready var header_actions: HBoxContainer = %HeaderActions
@onready var home_version: Label = %HomeVersion
@onready var profile_row: HBoxContainer = %ProfileRow
@onready var add_profile: Button = %AddProfile
@onready var check_connection: Button = %CheckConnection
@onready var power: Button = %Power
@onready var power_space: Control = %PowerSpace
@onready var scope: KitScope = %Scope
@onready var notice_space: Control = %NoticeSpace
@onready var grid: VBoxContainer = %Grid
@onready var upper: BoxContainer = %Upper
@onready var visual_cell: PanelContainer = %VisualCell
@onready var status_cell: PanelContainer = %StatusCell
@onready var logs_cell: PanelContainer = %LogsCell
@onready var display: VBoxContainer = %Display
@onready var actions: VBoxContainer = %Actions
@onready var hero_status_group: HBoxContainer = %Status
@onready var status_spinner: Control = %StatusSpinner
@onready var hero_status: KitCopyLabel = %HeroStatus
@onready var status_block: VBoxContainer = %StatusBlock
@onready var readout: PanelContainer = %Readout
@onready var readouts: BoxContainer = %Readouts
@onready var status_plate: PanelContainer = %StatusPlate
@onready var traffic_readouts: HFlowContainer = %TrafficReadouts
@onready var session_plate: PanelContainer = %SessionPlate
@onready var summary_heading: Label = %SummaryHeading
@onready var status_values: GridContainer = %StatusValues
@onready var session_values: GridContainer = %SessionValues
@onready var session_summary: GridContainer = %SessionSummary
@onready var connection_status: Label = %ConnectionStatus
@onready var connection_caption: Label = %ConnectionCaption
@onready var rx: Label = %Download
@onready var tx: Label = %Upload
@onready var session_time: Label = %SessionTime
@onready var time_caption: Label = %TimeCaption
@onready var session_rx: Label = %SessionRx
@onready var session_tx: Label = %SessionTx
@onready var session_interruptions: Label = %SessionInterruptions
@onready var events_heading: Label = %EventsHeading
@onready var entries: RichTextLabel = %Entries

# --- State ---

var available_profiles: Array[ProfileInfo] = []
var _recent_lines: Array[String] = []
var _recent_capacity: int = 1

# --- Lifecycle ---

func _ready() -> void:
	hero_status_group.resized.connect(_size_status_label)
	hero_status.theme_changed.connect(_size_status_label)
	if classic_panel:
		scope.glass_display = false
		home_header.show()
		home_version.text = Constants.VERSION
		add_profile.reparent(header_actions, false)
		hero_status_group.show()
		status_cell.item_rect_changed.connect(statistics_layout_changed.emit)
		for panel: PanelContainer in [visual_cell, status_cell, readout]:
			panel.theme_type_variation = &"KitBarePanel"
		status_plate.theme_type_variation = &"KitStatsWell"
		session_values.reparent(traffic_readouts, false)
		session_plate.hide()
		logs_cell.hide()
		_configure_home()
	add_profile.pressed.connect(import_requested.emit)
	check_connection.pressed.connect(connection_check_requested.emit)
	profile.item_selected.connect(profile_selected.emit)
	power.pressed.connect(power_requested.emit)
	scope.mascot.petted.connect(mascot_petted.emit)

# --- Public ---

func apply_density(density: Constants.UiDensity) -> void:
	var compact: bool = density == Constants.UiDensity.COMPACT
	KitControlSize.present_icon_action(check_connection, compact)
	KitControlSize.present_icon_action(add_profile, compact)
	display.add_theme_constant_override("separation", 3 if compact else 6)
	actions.add_theme_constant_override("separation", 9 if compact else 12)
	var height: float = 92.0 if compact else 108.0
	var extra_space: float = maxf(0.0, get_viewport_rect().size.y - 480.0)
	scope.custom_minimum_size = Vector2(0.0, minf(height + extra_space * 0.6, Constants.MASCOT_MAX_HEIGHT))
	# Reserve the phone notice area below statistics, independent of alert visibility.
	var notice_parent: Container = upper if compact else display
	if classic_panel and notice_space.get_parent() != notice_parent:
		notice_space.reparent(notice_parent, false)
	notice_space.visible = classic_panel and extra_space > 0.0
	notice_space.custom_minimum_size.y = minf(extra_space * 0.4, 128.0)


func statistics_bounds() -> Rect2:
	return status_cell.get_global_rect()


func present_profiles(profiles: Array[ProfileInfo], selected: int) -> void:
	available_profiles = profiles
	profile.clear()
	profile.accessibility_description = ""
	if profiles.is_empty():
		profile.add_item("Профиль VPN")
		profile.select(0)
		return
	for index: int in profiles.size():
		var item: ProfileInfo = profiles[index]
		profile.add_item(item.name)
		profile.set_item_icon(index, VpnPresentation.TRANSPORT_BADGES.get(item.transport))
		profile.choices.set_item_tooltip(index, VpnPresentation.transport_name(item.transport))
	profile.select(selected)
	if selected >= 0:
		profile.accessibility_description = VpnPresentation.transport_name(profiles[selected].transport)


func set_tracking(enabled: bool) -> void:
	scope.mascot.tracking_enabled = enabled


func present(view: VpnView, command_error_code: int = Constants.ErrorCode.NONE, intent: Constants.PowerIntent = Constants.PowerIntent.NONE) -> void:
	var snapshot: ConnectionSnapshot = view.snapshot
	var connected: bool = view.synchronized and snapshot.state == Constants.ConnectionState.CONNECTED
	var has_profiles: bool = not available_profiles.is_empty()
	var failed: bool = snapshot.state == Constants.ConnectionState.ERROR or not view.sync_message.is_empty()
	var loading: bool = not view.received and not failed
	var state: Constants.ConnectionState = snapshot.state
	if failed and not view.received:
		state = Constants.ConnectionState.ERROR
	var stopping: bool = intent == Constants.PowerIntent.DISCONNECT or state == Constants.ConnectionState.DISCONNECTING
	var disconnect: bool = snapshot.is_active() or intent != Constants.PowerIntent.NONE
	scope.present(state, loading)
	if not classic_panel:
		scope.present_traffic(snapshot.stats if connected else null)
	connection_status.text = VpnPresentation.status(view)
	connection_status.tooltip_text = view.sync_message if not view.sync_message.is_empty() else (VpnPresentation.error_message(snapshot.last_error.code) if snapshot.last_error != null else "")
	if failed:
		connection_status.add_theme_color_override("font_color", _error_color())
	else:
		connection_status.remove_theme_color_override("font_color")
	profile.disabled = not has_profiles or disconnect or not view.synchronized
	add_profile.disabled = not view.synchronized
	check_connection.disabled = not connected
	power.disabled = not view.synchronized or stopping
	power.visible = view.received
	power_space.visible = not view.received
	if classic_panel:
		_present_power_style(has_profiles, disconnect)
	else:
		power.theme_type_variation = &"KitDisconnect" if disconnect else &"KitConnect"
		power.set_pressed_no_signal(disconnect and not stopping)
	power.text = VpnPresentation.action_text(disconnect, has_profiles)
	power.accessibility_name = power.text
	if power_space.visible:
		power_space.custom_minimum_size.y = power.get_combined_minimum_size().y
	rx.text = tr("%s/с") % VpnFormat.bytes(snapshot.stats.rx_bytes_per_second) if connected else "—"
	tx.text = tr("%s/с") % VpnFormat.bytes(snapshot.stats.tx_bytes_per_second) if connected else "—"
	var session_running: bool = connected or (view.synchronized and state == Constants.ConnectionState.RECONNECTING)
	session_time.text = VpnFormat.duration(snapshot.stats.elapsed_seconds) if session_running else "—"
	session_rx.text = VpnFormat.bytes(snapshot.stats.rx_bytes) if connected else "—"
	session_tx.text = VpnFormat.bytes(snapshot.stats.tx_bytes) if connected else "—"
	var interruptions: int = snapshot.stats.interruptions if session_running else -1
	session_interruptions.text = str(interruptions) if interruptions >= 0 else "—"
	if classic_panel:
		# Keep the responsive readout in the layout so the frog and action never jump.
		status_cell.modulate.a = 1.0 if session_running else 0.0
		status_cell.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED if session_running else Control.MOUSE_BEHAVIOR_DISABLED
		if interruptions > 0:
			session_interruptions.theme_type_variation = &"KitWarningText"
		elif interruptions == 0:
			session_interruptions.theme_type_variation = &"KitStatsZero"
		else:
			session_interruptions.theme_type_variation = &"KitStripValue"
		var connect_requested: bool = view.synchronized and intent == Constants.PowerIntent.CONNECT and not snapshot.is_active()
		var status_text: String = connection_status.text
		var pending: bool = loading
		if view.synchronized:
			if stopping:
				status_text = tr("Отключение…")
			elif connect_requested or state == Constants.ConnectionState.CONNECTING:
				status_text = tr("Подключение")
			pending = pending or connect_requested or stopping or state in [Constants.ConnectionState.CONNECTING, Constants.ConnectionState.RECONNECTING]
		var error_code: int = command_error_code
		if error_code == Constants.ErrorCode.NONE and not connect_requested:
			error_code = VpnPresentation.connection_error_code(view)
		_present_hero_status(state, status_text, pending, error_code)


func present_recent_log(lines: Array[String]) -> void:
	_recent_lines = lines
	_show_recent_lines()


func set_preview_layout(density: Constants.UiDensity, width: float, height: float) -> void:
	var phone: bool = density == Constants.UiDensity.COMPACT
	upper.vertical = phone
	var horizontal: int = Control.SIZE_FILL if phone else Control.SIZE_SHRINK_CENTER
	grid.size_flags_horizontal = horizontal
	profile_row.size_flags_horizontal = horizontal
	logs_cell.visible = not phone
	session_values.visible = not phone
	summary_heading.visible = phone
	summary_heading.text = "Статус"
	add_theme_constant_override("separation", 10 if phone else 18)
	upper.add_theme_constant_override("separation", 8 if phone else 26)
	grid.add_theme_constant_override("separation", 10 if phone else 26)
	display.add_theme_constant_override("separation", 4 if phone else 8)
	var gap: float = upper.get_theme_constant("separation")
	var profile_band: float = profile_row.get_combined_minimum_size().y + get_theme_constant("separation")
	var body_height: float = height - profile_band
	var row_gap: float = grid.get_theme_constant("separation")
	var column_width: float = width if phone else floorf(minf(width - gap, body_height - row_gap) / 2.0)
	var layout_width: float = width if phone else 2.0 * column_width + gap
	var value_width: float = maxf(0.0, column_width * (0.55 if phone else 0.37))
	connection_status.custom_minimum_size.x = value_width
	profile_row.custom_minimum_size.x = layout_width
	grid.custom_minimum_size.x = layout_width
	_size_readout(height < 570.0)
	visual_cell.custom_minimum_size.x = 0.0 if phone else column_width
	status_cell.custom_minimum_size.x = visual_cell.custom_minimum_size.x
	var control_band: float = power.get_combined_minimum_size().y + display.get_theme_constant("separation")
	var scope_height: float = column_width - control_band
	if phone:
		scope_height = minf(width, body_height - control_band - status_cell.get_combined_minimum_size().y - gap)
	scope.custom_minimum_size = Vector2(0.0, maxf(0.0, scope_height))
	scope.size_flags_horizontal = Control.SIZE_FILL
	scope.set_frog_size(0.52 if phone else 0.44)
	if not phone:
		var event_chrome: float = logs_cell.get_combined_minimum_size().y - entries.get_combined_minimum_size().y
		event_chrome += entries.get_theme_stylebox("normal").get_minimum_size().y
		var line_height: float = entries.get_theme_font("normal_font").get_height(entries.get_theme_font_size("normal_font_size"))
		line_height = ceilf(line_height) + entries.get_theme_constant("line_separation")
		var event_height: float = body_height - row_gap - upper.get_combined_minimum_size().y - event_chrome
		_recent_capacity = maxi(1, floori(event_height / line_height))
		_show_recent_lines()


# --- Private ---

func _configure_home() -> void:
	upper.vertical = true
	readouts.vertical = true
	summary_heading.hide()
	connection_caption.hide()
	connection_status.hide()
	time_caption.reparent(session_summary, false)
	session_time.reparent(session_summary, false)
	session_summary.move_child(time_caption, 0)
	session_summary.move_child(session_time, 1)
	traffic_readouts.move_child(session_summary, -1)
	session_summary.show()
	status_values.custom_minimum_size.x = TRAFFIC_COLUMN_MIN_WIDTH
	session_values.custom_minimum_size.x = TRAFFIC_COLUMN_MIN_WIDTH
	session_summary.custom_minimum_size.x = TRAFFIC_COLUMN_MIN_WIDTH
	for control: Control in [profile_row, grid]:
		control.size_flags_horizontal = Control.SIZE_FILL
		control.custom_minimum_size.x = 0.0
	for control: Control in [visual_cell, status_cell]:
		control.size_flags_horizontal = Control.SIZE_FILL
		control.custom_minimum_size.x = 0.0
	for control: Control in [grid, upper, visual_cell]:
		control.size_flags_vertical = Control.SIZE_EXPAND_FILL
	display.size_flags_vertical = Control.SIZE_FILL
	display.alignment = BoxContainer.ALIGNMENT_CENTER
	status_block.size_flags_horizontal = Control.SIZE_FILL
	power.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	power.toggle_mode = false
	power.alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_theme_constant_override("separation", 6)
	grid.add_theme_constant_override("separation", 8)
	upper.add_theme_constant_override("separation", 4)
	connection_status.custom_minimum_size.x = 64.0
	_size_readout(true)
	scope.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	scope.size_flags_horizontal = Control.SIZE_FILL
	# The scope sizes its mascot relative to the allotted area.
	scope.set_frog_size(0.94)


func _present_power_style(has_profiles: bool, disconnect: bool) -> void:
	if disconnect:
		power.theme_type_variation = &"KitErrorAction"
		power.icon = DISCONNECT_ICON
	elif has_profiles:
		power.theme_type_variation = &"KitSuccessAction"
		power.icon = CONNECT_ICON
	else:
		power.theme_type_variation = &"KitLabeledIconButton"
		power.icon = ADD_ICON


func _present_hero_status(state: Constants.ConnectionState, status_text: String, pending: bool, error_code: int) -> void:
	var failed: bool = error_code != Constants.ErrorCode.NONE
	status_spinner.visible = pending and not failed
	var caption: String = VpnPresentation.error_identifier(error_code) if failed else status_text
	if hero_status.text != caption:
		hero_status.text = caption
	hero_status.set_selectable(failed)
	hero_status.tooltip_text = connection_status.text if failed and hero_status.text != connection_status.text else ""
	hero_status.size_flags_horizontal = Control.SIZE_FILL if status_spinner.visible else Control.SIZE_EXPAND_FILL
	var wrap: bool = pending or failed
	hero_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wrap else TextServer.AUTOWRAP_OFF
	_size_status_label()
	if failed:
		hero_status.add_theme_color_override("default_color", get_theme_color("log_error", "App"))
	elif pending:
		hero_status.add_theme_color_override("default_color", get_theme_color("log_warn", "App"))
	elif state == Constants.ConnectionState.CONNECTED:
		hero_status.add_theme_color_override("default_color", get_theme_color("log_core", "App"))
	else:
		hero_status.remove_theme_color_override("default_color")


func _size_status_label() -> void:
	if not status_spinner.visible:
		hero_status.custom_minimum_size.x = 0.0
		return
	var font: Font = hero_status.get_theme_font("normal_font")
	var font_size: int = hero_status.get_theme_font_size("normal_font_size")
	var text_width: float = font.get_string_size(hero_status.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var available: float = hero_status_group.size.x
	available -= status_spinner.get_combined_minimum_size().x + hero_status_group.get_theme_constant("separation")
	hero_status.custom_minimum_size.x = clampf(available, 0.0, ceilf(text_width))


func _size_readout(compact: bool) -> void:
	for table: GridContainer in [status_values, session_values, session_summary]:
		table.add_theme_constant_override("v_separation", 2 if compact else 4)
		for index: int in table.get_child_count():
			var label: Label = table.get_child(index) as Label
			var caption: bool = index % 2 == 0
			if not classic_panel or label != session_interruptions:
				label.theme_type_variation = &"KitStripValue"
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if caption else HORIZONTAL_ALIGNMENT_RIGHT
			label.add_theme_font_size_override("font_size", 11 if compact else 12)
			if label.has_theme_color_override("font_color"):
				label.add_theme_color_override("font_color", _error_color())
	summary_heading.add_theme_font_size_override("font_size", 16 if compact else 18)
	events_heading.add_theme_font_size_override("font_size", 16 if compact else 18)


func _show_recent_lines() -> void:
	var lines: Array[String] = _recent_lines.slice(maxi(0, _recent_lines.size() - _recent_capacity))
	var text: String = "\n".join(lines) if not lines.is_empty() else "Пока нет событий"
	if entries.text != text:
		entries.text = text


func _error_color() -> Color:
	return get_theme_color("log_error", "App") if classic_panel else ERROR_TEXT

class_name AppNoticeOverlay extends Control

# --- @onready ---

@onready var alert: AppAlert = %Alert

# --- State ---

var _animation: Tween
var _density: Constants.UiDensity = Constants.UiDensity.REGULAR
var _above_y: float = INF
var _view: VpnView = VpnView.new()
var _routing_open: bool = false
var _status_message: String = ""
var _status_error_code: int
var _status_toast_code: int

# --- Lifecycle ---

func _ready() -> void:
	alert.presentation_changed.connect(_on_notice_presented)
	SB.app_notice_requested.connect(show_notice)
	SB.operation_finished.connect(_on_operation_finished)
	SD.language_changed.connect(_on_language_changed)

# --- Handlers ---

func _on_notice_presented(active: bool) -> void:
	if _animation != null:
		_animation.kill()
		_animation = null
	if not active:
		return
	_reveal(0.0)
	_animation = create_tween().set_trans(Tween.TRANS_CUBIC)
	_animation.tween_method(_reveal, 0.0, 1.0, 0.2).set_ease(Tween.EASE_OUT)
	_animation.tween_interval(8.0)
	_animation.tween_method(_reveal, 1.0, 0.0, 0.16).set_ease(Tween.EASE_IN)
	_animation.tween_callback(alert.clear)


func _on_operation_finished(message: String, error_code: int, connection_command: bool) -> void:
	show_notice(message, Constants.AlertKind.ERROR, Constants.ErrorCode.NONE if connection_command else error_code)


func _on_language_changed() -> void:
	present_status(_view, _routing_open)

# --- Public ---

func set_area(area: Rect2, density: Constants.UiDensity, above_y: float) -> void:
	position = area.position
	size = area.size
	_density = density
	_above_y = above_y
	var inset: float = 8.0 if density == Constants.UiDensity.COMPACT else 16.0
	var width: float = clampf(area.size.x - 2.0 * inset, 0.0, 520.0)
	alert.offset_left = -(area.size.x + width) * 0.5
	alert.offset_right = alert.offset_left + width
	_reveal(alert.modulate.a)


func show_notice(message: String, kind: Constants.AlertKind, error_code: int = Constants.ErrorCode.NONE) -> void:
	alert.present(message, kind, true, error_code)


func present_status(next: VpnView, routing_open: bool) -> void:
	_view = next
	_routing_open = routing_open
	var message: String = ""
	var error_code: int = VpnPresentation.connection_error_code(next)
	var toast_code: int = Constants.ErrorCode.NONE
	var kind: Constants.AlertKind = Constants.AlertKind.ERROR
	if not next.synchronized and not next.sync_message.is_empty():
		message = next.sync_message
		kind = Constants.AlertKind.WARNING
	elif routing_open and next.routing.error != null:
		error_code = next.routing.error.code
		toast_code = error_code
		message = VpnPresentation.error_message(error_code)
	elif next.snapshot.state == Constants.ConnectionState.ERROR:
		message = VpnPresentation.error_message(error_code)
	elif next.journal_error != null:
		error_code = next.journal_error.code
		toast_code = error_code
		message = VpnPresentation.error_message(error_code)
		kind = Constants.AlertKind.WARNING
	if message != _status_message or error_code != _status_error_code:
		if not message.is_empty():
			show_notice(message, kind, toast_code)
		elif alert.message_label.text == _status_message and alert.error_code == _status_toast_code:
			alert.clear()
		_status_message = message
		_status_error_code = error_code
		_status_toast_code = toast_code

# --- Private ---

func _reveal(progress: float) -> void:
	alert.modulate.a = progress
	var height: float = alert.get_combined_minimum_size().y
	var inset: float = 12.0 if _density == Constants.UiDensity.COMPACT else 16.0
	var bottom: float = minf(size.y - inset, _above_y - position.y - 12.0)
	alert.offset_bottom = bottom - size.y + lerpf(8.0, 0.0, progress)
	alert.offset_top = alert.offset_bottom - height

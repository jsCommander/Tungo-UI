class_name FrogMascot extends Control

# --- Signals ---

signal petted

# --- Exports ---

@export var use_phone: bool = OS.has_feature("android")

# --- @onready ---

@onready var rig: Node2D = %Rig
@onready var artwork: Frog715 = %Artwork
@onready var mood_effects: FrogMoodEffects = %MoodEffects

# --- State ---

var connection_state: Constants.ConnectionState = Constants.ConnectionState.DISCONNECTED
var expression: StringName = &"sleep"
var tracking_enabled: bool = true
var gaze_target: Vector2 = Vector2.ZERO
var _loading: bool = false
var _has_target: bool = false
var _gaze: Vector2 = Vector2.ZERO
var _time: float = 0.0
var _motion_time: float = 0.0
var _peek_until: float = 0.0
var _sip_time: float = -1.0
var _rain_time: float = -1.0
var _work_time: float = 0.0
var _coffee_next: bool = true
var _device_time: float = 0.0
var _squash: float = 0.0
var _pet_tween: Tween
var _pet_pressed: bool = false

# --- Lifecycle ---

func _ready() -> void:
	resized.connect(_on_resized)
	gui_input.connect(_on_gui_input)
	get_window().focus_exited.connect(_on_focus_exited)
	_apply_expression()
	_layout_rig()


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCROLL_BEGIN:
		_pet_pressed = false


func _input(event: InputEvent) -> void:
	if not tracking_enabled or not is_visible_in_tree():
		return
	if event is InputEventMouseMotion:
		look_at_point((event as InputEventMouseMotion).position)
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		look_at_point((event as InputEventMouseButton).position)
	elif event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		look_at_point((event as InputEventScreenTouch).position)
	elif event is InputEventKey and event.is_pressed():
		var focused: Control = get_viewport().gui_get_focus_owner()
		if is_instance_valid(focused):
			look_at_point(focused.get_global_rect().get_center())


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_time += delta
	_motion_time += delta
	_device_time += delta
	if expression == &"happy":
		if _sip_time >= 0.0:
			_sip_time += delta
			if _sip_time >= 5.4:
				_sip_time = -1.0
		if _rain_time >= 0.0:
			_rain_time += delta
			if _rain_time >= 4.4:
				_rain_time = -1.0
		_work_time += delta * (2.0 if _sip_time >= 2.4 else 1.0)
	if expression == &"peek" and _time >= _peek_until:
		_apply_expression()
	var direction: Vector2 = Vector2.ZERO
	if not _loading and _has_target and tracking_enabled:
		direction = (gaze_target - get_global_rect().get_center()) / 180.0
	_gaze = _gaze.lerp(direction.limit_length(1.0), 1.0 - exp(-delta * 12.0))
	_pose()
	_layout_rig()
	mood_effects.animate(_motion_time)

# --- Handlers ---

func _on_resized() -> void:
	_layout_rig()


func _on_focus_exited() -> void:
	_has_target = false
	_pet_pressed = false


func _on_gui_input(event: InputEvent) -> void:
	# Touch already produces mouse events. Let ScrollContainer cancel a drag
	# before treating the release as a single pet tap.
	if event is InputEventMouseButton:
		var click: InputEventMouseButton = event as InputEventMouseButton
		if click.button_index == MOUSE_BUTTON_LEFT:
			if not click.pressed and not click.canceled and _pet_pressed and Rect2(Vector2.ZERO, size).has_point(click.position):
				pet()
			_pet_pressed = click.pressed and not click.canceled
	elif event.is_action_pressed("ui_accept"):
		pet()
		accept_event()

# --- Public ---

func present(state: Constants.ConnectionState, loading: bool = false) -> void:
	if connection_state == state and _loading == loading and is_node_ready():
		return
	connection_state = state
	_loading = loading
	_peek_until = 0.0
	_sip_time = -1.0
	_rain_time = -1.0
	_work_time = 0.0
	if is_node_ready():
		_apply_expression()
		_layout_rig()


func look_at_point(point: Vector2) -> void:
	gaze_target = point
	_has_target = true


func pet() -> void:
	if _loading:
		return
	if connection_state == Constants.ConnectionState.DISCONNECTED:
		_peek_until = _time + 1.4
		_motion_time = 0.0
	if connection_state == Constants.ConnectionState.CONNECTED:
		_sip_time = 0.0 if _coffee_next else -1.0
		_rain_time = -1.0 if _coffee_next else 0.0
		_coffee_next = not _coffee_next
	_apply_expression()
	if is_instance_valid(_pet_tween):
		_pet_tween.kill()
	_pet_tween = create_tween()
	_pet_tween.tween_property(self, "_squash", 1.0, 0.09).set_trans(Tween.TRANS_QUAD)
	_pet_tween.tween_property(self, "_squash", -0.35, 0.12)
	_pet_tween.tween_property(self, "_squash", 0.0, 0.18)
	petted.emit()

# --- Private ---

func _expression_for_state() -> StringName:
	if _loading:
		return &"checking"
	match connection_state:
		Constants.ConnectionState.DISCONNECTED:
			return &"peek" if _time < _peek_until else &"sleep"
		Constants.ConnectionState.CONNECTED:
			return &"happy"
		Constants.ConnectionState.ERROR:
			return &"error"
		_:
			return &"checking"


func _apply_expression() -> void:
	var next: StringName = _expression_for_state()
	if expression != next:
		_motion_time = 0.0
		if expression != &"happy" and expression != &"error":
			_device_time = 0.0
	expression = next
	_pose()
	mood_effects.present(expression)
	mood_effects.animate(_motion_time)


func _pose() -> void:
	match expression:
		&"sleep":
			var breath: float = 0.5 - 0.5 * cos(_motion_time * TAU / 3.6)
			artwork.pose(&"sleep_peek", lerpf(6.0, 16.0, breath) / 18.0)
		&"error":
			artwork.pose(&"shake" if use_phone else &"smash", FrogAnimation.anger_phase(_motion_time))
		&"happy":
			if _sip_time >= 0.0 and _sip_time < 2.4:
				artwork.pose(&"sip_phone" if use_phone else &"sip", _sip_time)
			else:
				artwork.pose(&"texting" if use_phone else &"typing", fposmod(_work_time, 2.4), Vector2.ZERO, _rain_time)
		&"peek":
			artwork.pose(&"peek", _motion_time, _gaze)
		_:
			artwork.pose(&"think", fposmod(_motion_time, 2.4))
	if artwork.monitor.visible or artwork.phone.visible:
		artwork.reveal_device(smoothstep(0.0, 0.32, _device_time))


func _layout_rig() -> void:
	var factor: float = minf(size.x / 512.0, size.y / 416.0)
	var stretch: Vector2 = Vector2.ONE
	var tilt: float = 0.0
	var offset: float = 0.0
	var desk: bool = artwork.monitor.visible
	artwork.scale = Vector2.ONE * (0.48 if desk else 0.56)
	artwork.position = Vector2(-276, -400.8) if desk else Vector2(-285.6, -456)
	if expression == &"sleep":
		var breath: float = sin(_motion_time * TAU / 3.6)
		stretch = Vector2(1.0 - breath * 0.012, 1.0 + breath * 0.025)
	elif expression == &"happy":
		var sway: float = sin(_motion_time * TAU / 4.8)
		tilt = sway * 0.038
		offset = sway * 3.0
	elif expression == &"error":
		stretch = Vector2(1.08, 1.09)
		var mutter: float = sin(_motion_time * 22.0) * sin(_motion_time * 7.0)
		tilt = mutter * 0.012
		offset = mutter * 2.5
	rig.scale = factor * stretch * Vector2(1.0 + _squash * 0.12, 1.0 - _squash * 0.10)
	rig.rotation = tilt
	rig.position = Vector2(size.x / 2.0 + offset * factor, size.y)
	mood_effects.scale = Vector2.ONE * factor
	mood_effects.position = Vector2((size.x - 512.0 * factor) / 2.0, size.y - 416.0 * factor)

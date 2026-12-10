class_name FrogMascot extends Control

# --- Constants ---

const HAPPY: Texture2D = preload("res://assets/ui/mascot/rough/chill.png")
const SLEEP: Texture2D = preload("res://assets/ui/mascot/rough/sleep.png")
const GRUMPY: Texture2D = preload("res://assets/ui/mascot/rough/grumpy.png")
const HAPPY_LEFT_MASK: Texture2D = preload("res://assets/ui/mascot/rough/chill_left_mask.png")
const HAPPY_RIGHT_MASK: Texture2D = preload("res://assets/ui/mascot/rough/chill_right_mask.png")
const GRUMPY_LEFT_MASK: Texture2D = preload("res://assets/ui/mascot/rough/grumpy_left_mask.png")
const GRUMPY_RIGHT_MASK: Texture2D = preload("res://assets/ui/mascot/rough/grumpy_right_mask.png")

# --- Signals ---

signal petted

# --- @onready ---

@onready var rig: Node2D = %Rig
@onready var body: Sprite2D = %Body
@onready var _body_palette: ShaderMaterial = body.material as ShaderMaterial
@onready var left_eye: FrogEye = %LeftEye
@onready var right_eye: FrogEye = %RightEye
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
	var sleeping: bool = _is_sleeping()
	if sleeping != (expression == &"sleep"):
		_apply_expression()
	var direction: Vector2 = Vector2.ZERO
	if not _loading and _has_target and tracking_enabled:
		direction = (gaze_target - get_global_rect().get_center()) / 180.0
	_gaze = _gaze.lerp(direction.limit_length(1.0), 1.0 - exp(-delta * 12.0))
	left_eye.set_gaze(_gaze)
	right_eye.set_gaze(_gaze)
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
	if is_node_ready():
		_apply_expression()
		_layout_rig()


func look_at_point(point: Vector2) -> void:
	gaze_target = point
	_has_target = true


func pet() -> void:
	_peek_until = _time + 1.4
	_apply_expression()
	if is_instance_valid(_pet_tween):
		_pet_tween.kill()
	_pet_tween = create_tween()
	_pet_tween.tween_property(self, "_squash", 1.0, 0.09).set_trans(Tween.TRANS_QUAD)
	_pet_tween.tween_property(self, "_squash", -0.35, 0.12)
	_pet_tween.tween_property(self, "_squash", 0.0, 0.18)
	petted.emit()

# --- Private ---

func _is_sleeping() -> bool:
	return not _loading and connection_state == Constants.ConnectionState.DISCONNECTED and _time >= _peek_until


func _apply_expression() -> void:
	var sleeping: bool = _is_sleeping()
	var happy: bool = connection_state == Constants.ConnectionState.CONNECTED
	var error: bool = connection_state == Constants.ConnectionState.ERROR
	var next: StringName = &"sleep" if sleeping else (&"happy" if happy else (&"error" if error else &"checking"))
	if _loading:
		next = &"loading"
	if expression != next:
		_motion_time = 0.0
	expression = next
	body.texture = SLEEP if sleeping else (GRUMPY if error else HAPPY)
	left_eye.visible = not sleeping
	right_eye.visible = not sleeping
	if error:
		left_eye.configure(GRUMPY_LEFT_MASK, Rect2(128, 156, 124, 54), Vector2(36, 48), Vector2(0.55, 0.38))
		right_eye.configure(GRUMPY_RIGHT_MASK, Rect2(294, 140, 116, 62), Vector2(36, 48), Vector2(0.55, 0.40))
	else:
		left_eye.configure(HAPPY_LEFT_MASK, Rect2(135, 155, 123, 55))
		right_eye.configure(HAPPY_RIGHT_MASK, Rect2(280, 144, 128, 56))
	mood_effects.present(expression)
	tooltip_text = "Лягуха · загрузка" if _loading else "Лягуха · " + Constants.STATES[connection_state]


func _layout_rig() -> void:
	var factor: float = minf(size.x / 512.0, size.y / 416.0)
	var stretch: Vector2 = Vector2.ONE
	var tilt: float = 0.0
	var offset: float = 0.0
	var hop: float = 0.0
	var blush: float = 0.0
	if expression == &"sleep":
		var breath: float = sin(_motion_time * TAU / 3.6)
		stretch = Vector2(1.0 - breath * 0.012, 1.0 + breath * 0.025)
	elif expression == &"happy":
		var sway: float = sin(_motion_time * TAU / 4.8)
		tilt = sway * 0.038
		offset = sway * 3.0
	elif expression == &"loading":
		var phase: float = minf(fposmod(_motion_time, 1.05) / 0.58, 1.0)
		hop = 38.0 * sin(phase * PI)
	elif expression == &"error":
		blush = FrogAnimation.anger_amount(_motion_time)
		stretch = Vector2(1.0 + blush * 0.08, 1.0 + blush * 0.09)
		var mutter: float = sin(_motion_time * 22.0) * sin(_motion_time * 7.0) * blush
		tilt = mutter * 0.012
		offset = mutter * 2.5
	_body_palette.set_shader_parameter("error_amount", blush)
	rig.scale = factor * stretch * Vector2(1.0 + _squash * 0.12, 1.0 - _squash * 0.10)
	rig.rotation = tilt
	rig.position = Vector2(size.x / 2.0 + offset * factor, size.y - hop * factor)
	mood_effects.scale = Vector2.ONE * factor
	mood_effects.position = Vector2((size.x - 512.0 * factor) / 2.0, size.y - 416.0 * factor)

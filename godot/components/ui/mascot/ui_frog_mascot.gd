class_name FrogMascot extends Control

# --- Constants ---

const WORK_REACTIONS: Array[StringName] = [&"sip", &"pill", &"protest"]
const BOOST_SECONDS: float = 3.0
const RAIN_SECONDS: float = 4.4

# --- Signals ---

signal petted

# --- @onready ---

@onready var rig: Node2D = %Rig
@onready var artwork: FrogRig = %Artwork
@onready var mood_effects: FrogMoodEffects = %MoodEffects

# --- State ---

var connection_state: Constants.ConnectionState = Constants.ConnectionState.DISCONNECTED
var expression: StringName = &"sleep"
var tracking_enabled: bool = true
var gaze_target: Vector2 = Vector2.ZERO
var _loading: bool = false
var _has_target: bool = false
var _gaze: Vector2 = Vector2.ZERO
var _motion_time: float = 0.0
var _reaction: StringName = &""
var _reaction_time: float = 0.0
var _next_reaction: int = 0
var _work_time: float = 0.0
var _device_time: float = 0.0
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
	elif event is InputEventScreenDrag:
		look_at_point((event as InputEventScreenDrag).position)
	elif event is InputEventKey and event.is_pressed():
		var focused: Control = get_viewport().gui_get_focus_owner()
		if is_instance_valid(focused):
			look_at_point(focused.get_global_rect().get_center())


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_motion_time += delta
	_device_time += delta
	if _reaction != &"":
		_reaction_time += delta
		if _reaction_time >= _reaction_duration():
			_reaction = &""
			_apply_expression()
	if _reaction == &"wave" and _reaction_time >= artwork.follow_start:
		var direction: Vector2 = Vector2.ZERO
		if _has_target and tracking_enabled:
			direction = (gaze_target - get_global_rect().get_center()) / 180.0
		_gaze = _gaze.lerp(direction.limit_length(1.0), 1.0 - exp(-delta * 12.0))
	elif expression == &"happy":
		if _reaction == &"sip":
			_work_time = maxf(0.0, _reaction_time - artwork.sip.length) * 2.0
		elif _reaction == &"pill":
			_work_time = maxf(0.0, _reaction_time - artwork.swallow.length)
		elif _reaction != &"protest":
			_work_time += delta
	_pose()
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
	_reaction = &""
	_work_time = 0.0
	if is_node_ready():
		_apply_expression()


func look_at_point(point: Vector2) -> void:
	gaze_target = point
	_has_target = true


func pet() -> void:
	if _loading or _reaction != &"":
		return
	_reaction_time = 0.0
	if connection_state == Constants.ConnectionState.DISCONNECTED:
		_reaction = &"wave"
		_gaze = Vector2.ZERO
	elif connection_state == Constants.ConnectionState.CONNECTED:
		_reaction = WORK_REACTIONS[_next_reaction]
		_next_reaction = (_next_reaction + 1) % WORK_REACTIONS.size()
		_work_time = 0.0
	_apply_expression()
	petted.emit()

# --- Private ---

func _reaction_duration() -> float:
	match _reaction:
		&"wave":
			return artwork.wave.length
		&"sip":
			return artwork.sip.length + BOOST_SECONDS
		&"protest":
			return artwork.protest.length
		&"pill":
			return artwork.swallow.length + RAIN_SECONDS
		_:
			return 0.0


func _expression_for_state() -> StringName:
	if _loading:
		return &"checking"
	match connection_state:
		Constants.ConnectionState.DISCONNECTED:
			return &"wave" if _reaction == &"wave" else &"sleep"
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
			artwork.pose(&"smash", FrogAnimation.anger_phase(_motion_time))
		&"happy":
			var sipping: bool = _reaction == &"sip" and _reaction_time < artwork.sip.length
			var swallowing: bool = _reaction == &"pill" and _reaction_time < artwork.swallow.length
			if _reaction == &"protest" or sipping or swallowing:
				artwork.pose(_reaction, _reaction_time)
			else:
				var rain_time: float = _work_time if _reaction == &"pill" else -1.0
				artwork.pose(&"typing", fposmod(_work_time, 2.4), Vector2.ZERO, rain_time)
		&"wave":
			artwork.pose(&"wave", _reaction_time, _gaze)
		_:
			artwork.pose(&"think", fposmod(_motion_time, 2.4))
	if artwork.monitor.visible:
		artwork.reveal_desk(smoothstep(0.0, 0.32, _device_time))


func _layout_rig() -> void:
	var factor: float = minf(size.x / 512.0, size.y / 416.0)
	rig.scale = Vector2.ONE * factor
	rig.position = Vector2(size.x / 2.0, size.y)
	mood_effects.scale = Vector2.ONE * factor
	mood_effects.position = Vector2((size.x - 512.0 * factor) / 2.0, size.y - 416.0 * factor)

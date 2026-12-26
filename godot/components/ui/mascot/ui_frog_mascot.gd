class_name FrogMascot extends Control

# --- Constants ---

const WORK_REACTIONS: Array[StringName] = [&"coffee", &"matrix", &"protest", &"butterfly"]

# --- Signals ---

signal petted

# --- @onready ---

@onready var player: AnimationPlayer = %AnimationPlayer
@onready var _chest: Bone2D = %Chest
@onready var rig: Node2D = %Rig
@onready var left_paw: Bone2D = %PawL
@onready var right_paw: Bone2D = %PawR
@onready var whiskers: Bone2D = %Whiskers
@onready var placard: Sprite2D = %Placard
@onready var sleep_sign: Sprite2D = %FxSleepArt
@onready var idea: Label = %Idea
@onready var left_eye: Sprite2D = %PupilLArt
@onready var right_eye: Sprite2D = %PupilRArt
@onready var upper_lid: Sprite2D = %UpperLidL
@onready var lower_lid: Sprite2D = %LowerLidL
@onready var right_upper_lid: Sprite2D = %UpperLidR
@onready var right_lower_lid: Sprite2D = %LowerLidR
@onready var _left_rest: Vector2 = left_eye.position
@onready var _right_rest: Vector2 = right_eye.position
@onready var monitor: Sprite2D = %Monitor
@onready var monitor_fault: Node2D = %Fault
@onready var monitor_glow: Sprite2D = %MonitorGlow
@onready var keyboard: Sprite2D = %Keyboard
@onready var coffee: Sprite2D = %Coffee
@onready var sparks: Node2D = %Sparks
@onready var left_fire: ColorRect = %FireL
@onready var right_fire: ColorRect = %FireR
@onready var pill: Sprite2D = %Pill
@onready var glasses: Sprite2D = %Glasses
@onready var thought: Sprite2D = %Thought
@onready var body: Sprite2D = %BodyArt
@onready var mood_effects: Node2D = %MoodEffects
@onready var first_shout: Label = %First
@onready var second_shout: Label = %Second

# --- State ---

var _previous_height: float = 1.0

var connection_state: Constants.ConnectionState = Constants.ConnectionState.DISCONNECTED
var tracking_enabled: bool = true
var gaze_target: Vector2 = Vector2.ZERO
var _loading: bool = false
var _has_target: bool = false
var _gaze: Vector2 = Vector2.ZERO
var _reacting: bool = false
var _next_reaction: int = 0
var _pet_pressed: bool = false

# --- Lifecycle ---

func _ready() -> void:
	resized.connect(_on_resized)
	gui_input.connect(_on_gui_input)
	get_window().focus_exited.connect(_on_focus_exited)
	player.animation_finished.connect(_on_animation_finished)
	visibility_changed.connect(_on_visibility_changed)
	_layout_rig()
	_play_state()
	_on_visibility_changed()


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
	if not is_visible_in_tree() or player.current_animation_position < player.get_animation(&"wave").get_marker_time(&"follow"):
		return
	var direction: Vector2 = Vector2.ZERO
	if _has_target and tracking_enabled:
		direction = (gaze_target - get_global_rect().get_center()) / 180.0
	_gaze = _gaze.lerp(direction.limit_length(1.0), 1.0 - exp(-delta * 12.0))
	_look(_gaze)

# --- Handlers ---

func _on_visibility_changed() -> void:
	player.active = is_visible_in_tree()


func _on_breath_transition() -> void:
	var weight: float = smoothstep(0.0, 0.22, player.current_animation_position)
	_chest.scale.y = lerpf(_previous_height, _chest.scale.y, weight)
	if weight >= 1.0:
		player.mixer_applied.disconnect(_on_breath_transition)


func _on_animation_finished(_clip: StringName) -> void:
	if _reacting:
		_play_state()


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
		_play_state()


func look_at_point(point: Vector2) -> void:
	gaze_target = point
	_has_target = true


func pet() -> void:
	if _loading or _reacting:
		return
	var clip: StringName
	if connection_state == Constants.ConnectionState.DISCONNECTED:
		clip = &"wave"
		set_process(true)
	elif connection_state == Constants.ConnectionState.CONNECTED:
		clip = WORK_REACTIONS[_next_reaction]
		_next_reaction = (_next_reaction + 1) % WORK_REACTIONS.size()
	else:
		return
	_reacting = true
	_play(clip)
	petted.emit()


# --- Private ---

func _look(direction: Vector2) -> void:
	var shift: Vector2 = direction * Vector2(19, 13)
	left_eye.position = _left_rest + shift
	right_eye.position = _right_rest + shift


func _play_state() -> void:
	_reacting = false
	set_process(false)
	_gaze = Vector2.ZERO
	_look(_gaze)
	match connection_state:
		Constants.ConnectionState.DISCONNECTED when not _loading:
			_play(&"sleep")
		Constants.ConnectionState.CONNECTED when not _loading:
			_play(&"typing")
		Constants.ConnectionState.ERROR when not _loading:
			_play(&"smash")
		_:
			_play(&"think")


func _play(clip: StringName) -> void:
	# Blend only an interrupted breath; props must switch on the first frame.
	_previous_height = _chest.scale.y
	if not is_equal_approx(_previous_height, 1.0) and not player.mixer_applied.is_connected(_on_breath_transition):
		player.mixer_applied.connect(_on_breath_transition)
	player.play(clip)
	player.advance(0.0)


func _layout_rig() -> void:
	var factor: float = minf(size.x / 512.0, size.y / 416.0)
	rig.scale = Vector2.ONE * factor
	rig.position = Vector2(size.x / 2.0, size.y)

class_name FrogRig extends Node2D

# --- Constants ---

const CODE_FONT: Font = preload("res://resources/fonts/roboto_mono_bold.tres")
const SYMBOLS: String = "01<>7:=+/$%#@{}[]"
const RAIN_FONT_SIZE: int = 50
const RAIN_ROW_HEIGHT: int = 54
const GRIP_LEFT: Texture2D = preload("res://assets/ui/mascot/parts/grip.L.png")
const GRIP_RIGHT: Texture2D = preload("res://assets/ui/mascot/parts/grip.R.png")

# --- @onready ---

@onready var _player: AnimationPlayer = %AnimationPlayer
@onready var wave: Animation = _player.get_animation(&"wave")
@onready var follow_start: float = wave.get_marker_time(&"follow")
@onready var sip: Animation = _player.get_animation(&"sip")
@onready var swallow: Animation = _player.get_animation(&"pill")
@onready var protest: Animation = _player.get_animation(&"protest")
@onready var _grip_start: float = protest.get_marker_time(&"grip")
@onready var _grip_end: float = protest.get_marker_time(&"release")
@onready var _left_arm: Polygon2D = %PawLArt
@onready var _right_arm: Polygon2D = %PawRArt
@onready var _open_left: Texture2D = _left_arm.texture
@onready var _open_right: Texture2D = _right_arm.texture
@onready var left_paw: Bone2D = %PawL
@onready var right_paw: Bone2D = %PawR
@onready var placard: Sprite2D = %Placard
@onready var sleep_sign: Sprite2D = %FxSleepArt
@onready var idea: Label = %Idea
@onready var _anger_sign: Sprite2D = %FxAngerArt
@onready var left_eye: Sprite2D = %PupilLArt
@onready var right_eye: Sprite2D = %PupilRArt
@onready var _left_lid: Sprite2D = %SleepLArt
@onready var _right_lid: Sprite2D = %SleepRArt
@onready var _left_brow: Bone2D = %LidL
@onready var _right_brow: Bone2D = %LidR
@onready var _left_rest: Vector2 = left_eye.position
@onready var _right_rest: Vector2 = right_eye.position
@onready var monitor: Sprite2D = %Monitor
@onready var monitor_glow: Sprite2D = %MonitorGlow
@onready var keyboard: Sprite2D = %Keyboard
@onready var coffee: Sprite2D = %Coffee
@onready var pill: Sprite2D = %Pill
@onready var glasses: Sprite2D = %Glasses
@onready var thought: Sprite2D = %Thought
@onready var body: Sprite2D = %BodyArt
@onready var _face: ShaderMaterial = body.material as ShaderMaterial
@onready var _skin: ShaderMaterial = _left_arm.material as ShaderMaterial

# --- State ---

var _rain_time: float = -1.0

# --- Lifecycle ---

func _draw() -> void:
	if _rain_time < 0.0:
		return
	for column: int in 18:
		var speed: float = 190.0 + float(column * 79 % 170)
		var head: float = fposmod(_rain_time * speed + column * 331, 795.0 + 9 * RAIN_ROW_HEIGHT)
		for row: int in 10:
			var y: float = head - row * RAIN_ROW_HEIGHT
			if y < 130.0 or y > 795.0:
				continue
			var index: int = (column * 13 + row * 7 + int(_rain_time * 7.0)) % SYMBOLS.length()
			var color: Color = Color("baffcf") if row == 0 else Color("28ec78")
			color.a = glasses.modulate.a * (1.0 - row * 0.1) * smoothstep(130.0, 210.0, y) * (1.0 - smoothstep(690.0, 795.0, y))
			draw_string(CODE_FONT, Vector2(97 + column * 47, y), SYMBOLS[index], HORIZONTAL_ALIGNMENT_LEFT, -1.0, RAIN_FONT_SIZE, color)

# --- Public ---

## The host owns the clock so hidden pages pause and the effects stay in sync.
func pose(clip: StringName, seconds: float, gaze: Vector2 = Vector2.ZERO, rain_time: float = -1.0) -> void:
	if _player.assigned_animation != clip:
		if _player.assigned_animation == &"protest":
			_left_brow.position.x = _left_brow.rest.origin.x
		_player.play(clip)
		_player.pause()
	_player.seek(seconds, true)
	if rain_time != _rain_time:
		_rain_time = rain_time
		glasses.visible = rain_time >= 0.0
		var amount: float = smoothstep(0.0, 0.38, rain_time) * (1.0 - smoothstep(4.0, 4.4, rain_time))
		glasses.modulate.a = amount
		glasses.position.y = -328.0 - 220.0 * (1.0 - amount)
		glasses.rotation = -0.035 - 0.27 * (1.0 - amount)
		queue_redraw()
	_anger_sign.hide()
	left_eye.visible = not _left_lid.visible
	right_eye.visible = not _right_lid.visible
	var shift: Vector2 = gaze * Vector2(19, 13)
	left_eye.position = _left_rest + shift
	right_eye.position = _right_rest + shift
	coffee.visible = clip == &"sip"
	pill.visible = clip == &"pill" and pill.modulate.a > 0.0
	placard.visible = clip == &"protest"
	var gripping: bool = placard.visible and seconds >= _grip_start and seconds < _grip_end
	if gripping != (_left_arm.texture == GRIP_LEFT):
		_left_arm.texture = GRIP_LEFT if gripping else _open_left
		_right_arm.texture = GRIP_RIGHT if gripping else _open_right
		_right_arm.z_index = _left_arm.z_index + int(gripping)
	monitor.visible = clip == &"typing" or clip == &"smash" or clip == &"pill" or coffee.visible or placard.visible
	keyboard.visible = monitor.visible
	idea.visible = clip == &"think"
	sleep_sign.visible = clip == &"sleep_peek" and _left_lid.visible and _right_lid.visible
	thought.visible = idea.visible or sleep_sign.visible
	if sleep_sign.visible:
		thought.position.y = 220.0 + 12.0 * cos(seconds * 5.0)
		sleep_sign.position = thought.position + Vector2(3, -12)
	var angry: bool = clip == &"smash"
	var heat: float = 1.0 if angry else 0.0
	_face.set_shader_parameter(&"anger", heat)
	_skin.set_shader_parameter(&"anger", heat)
	var glow: float = 0.82 + 0.12 * sin(seconds * 5.0) + 0.06 * sin(seconds * 18.0)
	monitor_glow.visible = angry
	monitor_glow.modulate.a = glow
	_face.set_shader_parameter(&"alarm", monitor_glow.visible)
	_face.set_shader_parameter(&"brightness", glow if monitor.visible else 0.0)


func pose_for_icon(clip: StringName, seconds: float) -> void:
	pose(clip, seconds)
	thought.hide()
	sleep_sign.hide()
	if clip == &"chill":
		for brow: Bone2D in [_left_brow, _right_brow]:
			brow.position.y = -416.0
			brow.scale.y = 0.72
		# The two eyes have different centers in the original drawing.
		left_eye.position = Vector2(5, 10)
		right_eye.position = Vector2(-3, 2)


func reveal_desk(amount: float) -> void:
	monitor.scale = Vector2.ONE * amount
	monitor.position.y = 824.0 - 150.0 * amount
	keyboard.scale.y = amount
	keyboard.offset.y = 42.0 * (1.0 - amount)
	monitor_glow.modulate.a *= amount

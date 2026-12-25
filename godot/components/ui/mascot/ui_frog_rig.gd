class_name FrogRig extends Node2D

# --- Constants ---

const CODE_FONT: Font = preload("res://resources/fonts/roboto_mono_bold.tres")
const SYMBOLS: String = "01<>7:=+/$%#@{}[]"

# --- @onready ---

@onready var _player: AnimationPlayer = %AnimationPlayer
@onready var sleep_sign: Sprite2D = %FxSleepArt
@onready var idea: Label = %Idea
@onready var _anger_sign: Sprite2D = %FxAngerArt
@onready var left_eye: Sprite2D = %PupilLArt
@onready var right_eye: Sprite2D = %PupilRArt
@onready var _left_lid: Sprite2D = %SleepLArt
@onready var _right_lid: Sprite2D = %SleepRArt
@onready var _left_upper_lid: Sprite2D = %LidLArt
@onready var _right_upper_lid: Sprite2D = %LidRArt
@onready var _left_rest: Vector2 = left_eye.position
@onready var _right_rest: Vector2 = right_eye.position
@onready var monitor: Sprite2D = %Monitor
@onready var monitor_glow: Sprite2D = %MonitorGlow
@onready var keyboard: Sprite2D = %Keyboard
@onready var phone: Sprite2D = %Phone
@onready var coffee: Sprite2D = %Coffee
@onready var glasses: Sprite2D = %Glasses
@onready var thought: Sprite2D = %Thought
@onready var body: Sprite2D = %BodyArt
@onready var _face: ShaderMaterial = body.material as ShaderMaterial
@onready var _skin: ShaderMaterial = %PawLArt.material as ShaderMaterial

# --- State ---

var _rain_time: float = -1.0

# --- Lifecycle ---

func _draw() -> void:
	if _rain_time < 0.0:
		return
	for column: int in 18:
		var speed: float = 190.0 + float(column * 79 % 170)
		var head: float = fposmod(_rain_time * speed + column * 331, 1050.0)
		for row: int in 10:
			var y: float = head - row * 36.0
			if y < 130.0 or y > 795.0:
				continue
			var index: int = (column * 13 + row * 7 + int(_rain_time * 7.0)) % SYMBOLS.length()
			var color: Color = Color("baffcf") if row == 0 else Color("28ec78")
			color.a = glasses.modulate.a * (1.0 - row * 0.1) * smoothstep(130.0, 210.0, y) * (1.0 - smoothstep(690.0, 795.0, y))
			draw_string(CODE_FONT, Vector2(102 + column * 47, y), SYMBOLS[index], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 33, color)

# --- Public ---

## The host owns the clock so hidden pages pause and the effects stay in sync.
func pose(clip: StringName, seconds: float, gaze: Vector2 = Vector2.ZERO, rain_time: float = -1.0) -> void:
	if _player.assigned_animation != clip:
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
	coffee.visible = clip == &"sip" or clip == &"sip_phone"
	monitor.visible = clip == &"typing" or clip == &"smash" or clip == &"sip"
	keyboard.visible = monitor.visible
	phone.visible = clip == &"texting" or clip == &"shake" or clip == &"sip_phone"
	idea.visible = clip == &"think"
	sleep_sign.visible = clip == &"sleep_peek" and _left_lid.visible and _right_lid.visible
	thought.visible = idea.visible or sleep_sign.visible
	if sleep_sign.visible:
		thought.position.y = 220.0 + 12.0 * cos(seconds * 5.0)
		sleep_sign.position = thought.position + Vector2(3, -12)
	var angry: bool = clip == &"smash" or clip == &"shake"
	var heat: float = 1.0 if angry else 0.0
	_face.set_shader_parameter(&"anger", heat)
	_skin.set_shader_parameter(&"anger", heat)
	var glow: float = 0.82 + 0.12 * sin(seconds * 5.0) + 0.06 * sin(seconds * 18.0)
	monitor_glow.visible = clip == &"smash"
	monitor_glow.modulate.a = glow
	_face.set_shader_parameter(&"alarm", monitor_glow.visible)
	_face.set_shader_parameter(&"brightness", glow if monitor.visible or phone.visible else 0.0)
	_face.set_shader_parameter(&"source", Vector2(0.5, 0.82) if phone.visible else Vector2(0.91, 0.57))


func pose_for_icon(clip: StringName, seconds: float) -> void:
	pose(clip, seconds)
	thought.hide()
	sleep_sign.hide()
	_left_upper_lid.visible = clip != &"chill"
	_right_upper_lid.visible = clip != &"chill"


func reveal_device(amount: float) -> void:
	if phone.visible:
		phone.scale = Vector2.ONE * amount
	else:
		monitor.scale = Vector2.ONE * amount
		monitor.position.y = 824.0 - 150.0 * amount
		keyboard.scale.y = amount
		keyboard.offset.y = 42.0 * (1.0 - amount)
		monitor_glow.modulate.a *= amount

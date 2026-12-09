class_name FrogEye extends Control

# --- @onready ---

@onready var pupil: TextureRect = %Pupil

# --- State ---

var gaze: Vector2 = Vector2.ZERO
var _home: Vector2 = Vector2(0.55, 0.18)

# --- Public ---

func configure(mask: Texture2D, rect: Rect2, pupil_size: Vector2 = Vector2(24, 36), home: Vector2 = Vector2(0.55, 0.18)) -> void:
	position = rect.position
	size = rect.size
	_home = home
	var shader: ShaderMaterial = pupil.material as ShaderMaterial
	shader.set_shader_parameter("eye_mask", mask)
	shader.set_shader_parameter("pupil_size", pupil_size / rect.size)
	set_gaze(Vector2.ZERO)


func set_gaze(direction: Vector2) -> void:
	gaze = direction.limit_length(1.0)
	var shader: ShaderMaterial = pupil.material as ShaderMaterial
	shader.set_shader_parameter("pupil_center", _home + gaze * Vector2(0.18, 0.15))

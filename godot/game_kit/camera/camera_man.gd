class_name CameraMan extends Camera2D

# --- Enums ---

enum CameraMode { IDLE, FOLLOW_TARGET, ARRIVE_TO_POINT }

# --- Exports ---

@export var smoothing: float = 2.5
@export var follow_target_offset: Vector2 = Vector2.ZERO
@export var arrive_point_min_distance: float = 5.0

# --- State ---

var _current_mode: CameraMode = CameraMode.IDLE
var _target_node: Node2D
var _arrive_point: Vector2 = Vector2.ZERO
var _shake_intensity: float = 10.0
var _shake_duration: float = 0.5
var _shake_timer: float = 0.0
var _shake_offset: Vector2 = Vector2.ZERO
var _zoom_start: Vector2 = Vector2.ONE
var _zoom_target: Vector2 = Vector2.ONE
var _zoom_duration: float = 1.0
var _zoom_timer: float = 0.0

# --- Lifecycle ---

func _physics_process(delta: float) -> void:
	_handle_shake_effect(delta)
	_handle_zoom_effect(delta)
	match _current_mode:
		CameraMode.FOLLOW_TARGET:
			if not is_instance_valid(_target_node):
				set_idle()
				return
			global_position = global_position.lerp(_target_node.global_position + follow_target_offset + _shake_offset,
				minf(1.0, smoothing * delta))
		CameraMode.ARRIVE_TO_POINT:
			global_position = global_position.lerp(_arrive_point + _shake_offset, minf(1.0, smoothing * delta))
			if global_position.distance_to(_arrive_point) < arrive_point_min_distance:
				global_position = _arrive_point
				set_idle()

# --- Public ---

func follow_target(target: Node2D) -> void:
	_target_node = target
	_current_mode = CameraMode.FOLLOW_TARGET


func arrive_to_point(point: Vector2) -> void:
	_arrive_point = point
	_current_mode = CameraMode.ARRIVE_TO_POINT


func set_idle() -> void:
	_current_mode = CameraMode.IDLE


func shake(intensity: float = -1.0, duration: float = -1.0) -> void:
	if intensity > 0.0:
		_shake_intensity = intensity
	if duration > 0.0:
		_shake_duration = duration
	_shake_timer = _shake_duration


func zoom_to(target_zoom: float, duration: float = 1.0) -> void:
	_zoom_start = zoom
	_zoom_target = Vector2(target_zoom, target_zoom)
	_zoom_duration = maxf(duration, 0.001)
	_zoom_timer = _zoom_duration

# --- Private ---

func _handle_shake_effect(delta: float) -> void:
	_shake_timer = maxf(0.0, _shake_timer - delta)
	var strength: float = _shake_intensity * _shake_timer / _shake_duration
	_shake_offset = Vector2(randf_range(-strength, strength), randf_range(-strength, strength))


func _handle_zoom_effect(delta: float) -> void:
	if _zoom_timer <= 0.0:
		return
	_zoom_timer = maxf(0.0, _zoom_timer - delta)
	zoom = _zoom_start.lerp(_zoom_target, 1.0 - _zoom_timer / _zoom_duration)

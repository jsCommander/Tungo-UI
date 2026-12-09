class_name ParticleEffect extends BasePooledEffect

# --- Exports ---

## Orient the emitter, not its material. World-space particles keep world gravity.
@export var directed: bool = false

# --- @onready ---

@onready var emitter: GPUParticles2D = %Emitter
@onready var _authored_texture: Texture2D = emitter.texture
@onready var _authored_transform: Transform2D = emitter.transform
@onready var _flight: ShaderMaterial = emitter.process_material as ShaderMaterial

# --- State ---

var _playing: bool = false
var _lifetime: Tween
var _authored_origin: Vector2
var _authored_target: Vector2

# --- Lifecycle ---

func _ready() -> void:
	assert(emitter.one_shot, "Pooled particle emitter must be one-shot: " + scene_file_path)
	emitter.finished.connect(_on_emission_finished)
	if _flight != null:
		_authored_origin = _flight.get_shader_parameter(&"origin")
		_authored_target = _flight.get_shader_parameter(&"target")


func _exit_tree() -> void:
	if _lifetime != null:
		_lifetime.kill()
	if is_instance_valid(emitter):
		emitter.emitting = false
		emitter.process_material = null

# --- Handlers ---

func _on_emission_finished() -> void:
	if _playing:
		_playing = false
		finished.emit()

# --- Public ---

func play(data: EffectData) -> void:
	var particles: ParticleEffectData = data as ParticleEffectData
	assert(particles != null, "ParticleEffect requires ParticleEffectData: " + scene_file_path)
	assert(emitter.speed_scale > 0.0, "Pooled particle emitter requires a positive speed_scale: " + scene_file_path)
	process_mode = Node.PROCESS_MODE_INHERIT
	emitter.texture = particles.texture if particles.texture != null else _authored_texture
	emitter.transform = global_transform.affine_inverse() * particles.emission_space * _authored_transform
	var to_space: Transform2D = particles.emission_space.affine_inverse()
	_place(to_space * global_position, to_space * particles.target)
	_playing = true
	emitter.restart()
	emitter.emitting = true
	# Hidden emitters and renderless launches may not receive GPU completion.
	# Bound the emission and its tail without simulating particles on the CPU.
	var cycle: float = emitter.lifetime * (2.0 - emitter.explosiveness) \
		+ maxf(emitter.lifetime * 0.2, 2.0 / 30.0)
	_lifetime = create_tween()
	_lifetime.tween_interval(cycle / emitter.speed_scale)
	_lifetime.finished.connect(_on_emission_finished)
	show()


func cancel() -> void:
	_playing = false
	if _lifetime != null:
		_lifetime.kill()
		_lifetime = null
	emitter.emitting = false
	emitter.texture = _authored_texture
	emitter.transform = _authored_transform
	if _flight != null:
		_flight.set_shader_parameter(&"origin", _authored_origin)
		_flight.set_shader_parameter(&"target", _authored_target)
	hide()
	process_mode = Node.PROCESS_MODE_DISABLED

# --- Private ---

func _place(origin: Vector2, target: Vector2) -> void:
	if _flight != null:
		_flight.set_shader_parameter(&"origin", origin)
		_flight.set_shader_parameter(&"target", target)
		return
	var direction: Vector2 = emitter.transform.basis_xform(target - origin)
	emitter.position = emitter.transform * origin
	if directed and not direction.is_zero_approx():
		emitter.rotation = direction.angle()

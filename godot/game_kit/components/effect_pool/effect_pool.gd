class_name EffectPool extends Node

class ScenePool extends RefCounted:
	# --- State ---

	var available: Array[BasePooledEffect] = []
	var instances: Array[BasePooledEffect] = []

# --- Exports ---

## Optional scene -> number of inactive instances to prepare before first use.
@export var prewarm_counts: Dictionary[PackedScene, int] = {}

# --- State ---

var _level: Node2D
var _scenes: Dictionary[PackedScene, ScenePool] = {}
var _active: Dictionary[BasePooledEffect, ScenePool] = {}

var active_count: int:
	get:
		return _active.size()
var available_count: int:
	get:
		var count: int = 0
		for scene_pool: ScenePool in _scenes.values():
			count += scene_pool.available.size()
		return count

# --- Lifecycle ---

func _ready() -> void:
	for scene: PackedScene in prewarm_counts:
		assert(scene != null and prewarm_counts[scene] >= 0,
			"EffectPool prewarm requires a scene and a non-negative count: " + str(get_path()))
	# The level joins its group in _ready(); add sibling effects after scene setup.
	_prewarm.call_deferred()


func _exit_tree() -> void:
	for scene_pool: ScenePool in _scenes.values():
		for instance: BasePooledEffect in scene_pool.instances:
			if is_instance_valid(instance):
				instance.queue_free()
	_active.clear()
	_scenes.clear()

# --- Handlers ---

func _on_instance_finished(instance: BasePooledEffect) -> void:
	assert(_active.has(instance), "Pooled effect finished more than once or while inactive.")
	_return_instance(instance)

# --- Public ---

func show(position: Vector2, scene: PackedScene, data: EffectData) -> void:
	assert(scene != null, "EffectPool.show requires a presentation scene.")
	if not _find_level():
		return
	var scene_pool: ScenePool = _scene_pool(scene)
	var instance: BasePooledEffect = _create_instance(scene, scene_pool) \
		if scene_pool.available.is_empty() else scene_pool.available.pop_back()
	_active[instance] = scene_pool
	instance.global_position = position
	instance.play(data)


func clear_all() -> void:
	for instance: BasePooledEffect in _active.keys():
		_return_instance(instance)

# --- Private ---

func _find_level() -> bool:
	if not is_instance_valid(_level):
		_level = get_tree().get_first_node_in_group("level") as Node2D
	return _level != null


func _scene_pool(scene: PackedScene) -> ScenePool:
	if not _scenes.has(scene):
		_scenes[scene] = ScenePool.new()
	return _scenes[scene]


func _prewarm() -> void:
	if not _find_level():
		return
	for scene: PackedScene in prewarm_counts:
		var scene_pool: ScenePool = _scene_pool(scene)
		while scene_pool.instances.size() < prewarm_counts[scene]:
			scene_pool.available.append(_create_instance(scene, scene_pool))


func _create_instance(scene: PackedScene, scene_pool: ScenePool) -> BasePooledEffect:
	var node: Node = scene.instantiate()
	var instance: BasePooledEffect = node as BasePooledEffect
	assert(instance != null, "Pooled scene root must extend BasePooledEffect: " + scene.resource_path)
	instance.hide()
	instance.process_mode = Node.PROCESS_MODE_DISABLED
	_level.add_child(instance)
	instance.finished.connect(_on_instance_finished.bind(instance))
	instance.cancel()
	scene_pool.instances.append(instance)
	return instance


func _return_instance(instance: BasePooledEffect) -> void:
	var scene_pool: ScenePool = _active[instance]
	_active.erase(instance)
	instance.cancel()
	scene_pool.available.append(instance)

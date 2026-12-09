class_name BaseLevel extends Node2D

# --- @onready ---

@onready var dialog_manager: DialogManager = %DialogManager

# --- Lifecycle ---

func _ready() -> void:
	add_to_group("level")


# --- Public ---

func open_modal(scene: PackedScene, data: Dictionary = {}) -> Dictionary:
	var result: Dictionary = await dialog_manager.open_dialog(scene, data)
	return result

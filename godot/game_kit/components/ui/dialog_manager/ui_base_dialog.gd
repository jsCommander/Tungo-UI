class_name BaseDialog extends Control

# --- Signals ---

# Adapted from game-teamlead/game_kit/components/dialog_manager/base_dialog.gd.
signal finished(data: Dictionary)

# --- State ---

var _closing: bool = false


# --- Lifecycle ---

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		close_dialog({})

# --- Public ---

func set_data(_data: Dictionary) -> void:
	pass


func close_dialog(data: Dictionary) -> void:
	if _closing:
		return
	_closing = true
	finished.emit(data)

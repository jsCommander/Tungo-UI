class_name DialogManager extends CanvasLayer

# --- @onready ---

# Same modal/pause contract as game-teamlead, with duplicate-open and cleanup guards.
@onready var dialog_root: Control = %DialogRoot
@onready var _dim: ColorRect = %Dim

# --- State ---

var is_open: bool = false
var current_dialog: BaseDialog
var _previous_pause: bool = false
var _pause_game: bool = false
var _previous_focus: Control


# --- Lifecycle ---

func _ready() -> void:
	hide()


func _exit_tree() -> void:
	if is_open and _pause_game:
		get_tree().paused = _previous_pause

# --- Handlers ---


func _on_dialog_finished(_result: Dictionary) -> void:
	var dialog: BaseDialog = current_dialog
	current_dialog = null
	is_open = false
	hide()
	# Remove it before resuming or allowing another modal to open this frame.
	dialog_root.remove_child(dialog)
	dialog.queue_free()
	if _pause_game:
		get_tree().paused = _previous_pause
	_pause_game = false
	if is_instance_valid(_previous_focus) and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
	_previous_focus = null


# --- Public ---

func apply_theme(surface_theme: Theme, dim_color: Color) -> void:
	dialog_root.theme = surface_theme
	_dim.color = dim_color


func close_dialog(result: Dictionary = {}) -> void:
	if is_open:
		current_dialog.close_dialog(result)


func open_dialog(scene: PackedScene, data: Dictionary, pause_game: bool = false) -> Signal:
	if is_open:
		return current_dialog.finished
	var dialog: BaseDialog = scene.instantiate()
	current_dialog = dialog
	is_open = true
	_previous_pause = get_tree().paused
	_pause_game = pause_game
	_previous_focus = get_viewport().gui_get_focus_owner()
	dialog.finished.connect(_on_dialog_finished, CONNECT_ONE_SHOT)
	show()
	dialog_root.add_child(dialog)
	dialog.set_data(data)
	if pause_game:
		get_tree().paused = true
	return dialog.finished

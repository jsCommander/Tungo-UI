class_name MascotStage extends Control

# --- Signals ---

signal petted

# --- @onready ---

@onready var mascot: FrogMascot = %Mascot

# --- Lifecycle ---

func _ready() -> void:
	resized.connect(_on_resized)
	mascot.petted.connect(_on_mascot_petted)
	_on_resized()

# --- Handlers ---

func _on_resized() -> void:
	var aspect: float = 512.0 / 416.0
	# Reserve the same artwork area for every expression. Extra space in the
	# session panel or a longer status must not scale the character.
	var height: float = clampf(size.x * 0.62 / aspect, 104.0, Constants.MASCOT_MAX_HEIGHT)
	custom_minimum_size.y = height
	mascot.size = Vector2(height * aspect, height)
	mascot.position = (size - mascot.size) / 2.0


func _on_mascot_petted() -> void:
	petted.emit()

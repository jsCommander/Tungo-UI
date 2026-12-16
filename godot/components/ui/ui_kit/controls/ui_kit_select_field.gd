@tool
class_name KitSelectField extends VBoxContainer

# --- Exports ---

@export var caption: String = "":
	set(value):
		caption = value
		if is_node_ready():
			_update_caption()
@export var show_caption: bool = true:
	set(value):
		show_caption = value
		if is_node_ready():
			_update_caption()
@export var control_size: KitControlSize.Size = KitControlSize.Size.MEDIUM:
	set(value):
		control_size = value
		if is_node_ready():
			select.set("control_size", control_size)

# --- @onready ---

@onready var label: Label = %Label
@onready var select: OptionButton = %Select

# --- Lifecycle ---

func _ready() -> void:
	_update_caption()
	select.set("control_size", control_size)

# --- Private ---

func _update_caption() -> void:
	label.text = caption
	label.visible = show_caption and not caption.is_empty()
	select.accessibility_name = caption

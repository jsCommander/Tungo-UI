@tool
class_name KitControlSize extends Control

# --- Enums ---

enum Size { SMALL, MEDIUM, LARGE }

# --- Constants ---

const HEIGHTS: Array[float] = [36.0, 44.0, 56.0]

# --- Exports ---

@export var control_size: Size = Size.MEDIUM:
	set(value):
		control_size = value
		_update_minimum_size()
@export var square: bool = false:
	set(value):
		square = value
		_update_minimum_size()
@export var emphasize_press_sound: bool = false

# --- Lifecycle ---

func _ready() -> void:
	_update_minimum_size()
	var control: Control = self
	var button: BaseButton = control as BaseButton
	if button != null and not Engine.is_editor_hint():
		button.pressed.connect(_on_press_sound)

func _make_custom_tooltip(for_text: String) -> Object:
	return make_hint(self, for_text)

# --- Handlers ---

func _on_press_sound() -> void:
	if emphasize_press_sound:
		SB.sfx_play_requested.emit(Constants.Sfx.POWER_BUTTON, 0.02, 0.55)
	else:
		SB.sfx_play_requested.emit(Constants.Sfx.BUTTON, 0.03, 0.26)

# --- Public ---

static func make_hint(source: Control, message: String) -> Label:
	var hint: Label = Label.new()
	hint.theme_type_variation = &"TooltipLabel"
	hint.text = source.atr(message)
	hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var font: Font = source.get_theme_font("font", "TooltipLabel")
	var font_size: int = source.get_theme_font_size("font_size", "TooltipLabel")
	var width: float = minf(340.0, maxf(1.0, source.get_viewport_rect().size.x - 48.0))
	# Godot positions the popup before an autowrapped Label has its final height.
	var paragraph: TextParagraph = TextParagraph.new()
	paragraph.width = width
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	paragraph.add_string(hint.text, font, font_size)
	var lines: PackedStringArray = []
	for line: int in paragraph.get_line_count():
		var span: Vector2i = paragraph.get_line_range(line)
		lines.append(hint.text.substr(span.x, span.y - span.x).strip_edges())
	hint.text = "\n".join(lines)
	return hint


static func present_icon_action(button: Button, compact: bool) -> void:
	button.text = "" if compact else button.accessibility_name
	button.theme_type_variation = &"KitIconButton" if compact else &"KitLabeledIconButton"
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
	button.expand_icon = compact
	button.tooltip_text = button.accessibility_name if compact else ""

# --- Private ---

func _update_minimum_size() -> void:
	var height: float = HEIGHTS[control_size]
	custom_minimum_size.y = height
	if square:
		custom_minimum_size.x = height

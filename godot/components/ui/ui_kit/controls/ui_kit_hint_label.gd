class_name KitHintLabel extends Label

# --- Exports ---

@export var show_clipped_text: bool = false

# --- State ---

var hint_title: String = ""

# --- Lifecycle ---

func _get_tooltip(_at_position: Vector2) -> String:
	if show_clipped_text:
		var font: Font = get_theme_font("font")
		var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, get_theme_font_size("font_size")).x
		return text if width > size.x else ""
	return tooltip_text


func _make_custom_tooltip(for_text: String) -> Object:
	return make_content(for_text)

# --- Public ---

func make_content(message: String) -> Control:
	var body: Label = KitControlSize.make_hint(self, message)
	if hint_title.is_empty():
		return body
	var column: VBoxContainer = VBoxContainer.new()
	var heading: Label = Label.new()
	heading.theme_type_variation = &"KitHintTitle"
	heading.text = tr(hint_title)
	column.add_child(heading)
	column.add_child(body)
	return column

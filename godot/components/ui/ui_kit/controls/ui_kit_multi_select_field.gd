class_name KitMultiSelectField extends VBoxContainer

# --- Signals ---

signal changed

# --- @onready ---

@onready var caption: Label = %Caption
@onready var menu: MenuButton = %Menu

# --- Lifecycle ---

func _ready() -> void:
	var popup: PopupMenu = menu.get_popup()
	popup.theme_type_variation = &"KitMultiSelectOptions"
	popup.hide_on_checkable_item_selection = false
	popup.index_pressed.connect(_on_option_pressed)

# --- Handlers ---

func _on_option_pressed(index: int) -> void:
	var popup: PopupMenu = menu.get_popup()
	popup.set_item_checked(index, not popup.is_item_checked(index))
	_update_summary()
	changed.emit()

# --- Public ---

func configure(label: String, options: PackedStringArray, selected: PackedStringArray, toolbar: bool, hints: Dictionary[String, String] = {}) -> void:
	caption.text = label
	caption.visible = not toolbar
	menu.accessibility_name = label
	var popup: PopupMenu = menu.get_popup()
	popup.clear()
	for option: String in options:
		popup.add_check_item(option)
		if hints.has(option):
			popup.set_item_tooltip(popup.item_count - 1, hints[option])
	present(selected)


func present(selected: PackedStringArray) -> void:
	var popup: PopupMenu = menu.get_popup()
	for index: int in popup.item_count:
		popup.set_item_checked(index, selected.has(popup.get_item_text(index)))
	_update_summary()


func selection() -> PackedStringArray:
	var result: PackedStringArray = []
	var popup: PopupMenu = menu.get_popup()
	for index: int in popup.item_count:
		if popup.is_item_checked(index):
			result.append(popup.get_item_text(index))
	return result

# --- Private ---

func _update_summary() -> void:
	var total: int = menu.get_popup().item_count
	var selected: PackedStringArray = selection()
	var summary: String = "все" if selected.size() == total else "%d из %d" % [selected.size(), total]
	menu.text = "%s: %s" % [caption.text, summary] if not caption.visible else ("Все" if selected.size() == total else summary)
	menu.tooltip_text = ", ".join(selected)

class_name KitCopyLabel extends RichTextLabel

# --- Lifecycle ---

func _make_custom_tooltip(for_text: String) -> Object:
	return KitControlSize.make_hint(self, for_text)


func _gui_input(event: InputEvent) -> void:
	if selection_enabled and event is InputEventScreenTouch and not event.pressed and not event.canceled:
		_show_selection_menu.call_deferred(event.position)

# --- Public ---

func set_selectable(enabled: bool) -> void:
	if selection_enabled == enabled:
		return
	selection_enabled = enabled
	context_menu_enabled = enabled
	focus_mode = Control.FOCUS_CLICK if enabled else Control.FOCUS_NONE
	mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE

# --- Private ---

func _show_selection_menu(point: Vector2) -> void:
	if not is_visible_in_tree() or get_selected_text().is_empty():
		return
	var menu: PopupMenu = get_menu()
	menu.position = Vector2i(get_screen_transform() * point)
	menu.popup()

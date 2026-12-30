class_name UiTestFixture extends Node

# --- Constants ---

const TestData: Script = preload("res://tests/support/test_data.gd")
const APP: PackedScene = preload("res://app/app.tscn")

# --- @onready ---

@onready var tests: TestSuite = %Tests

# --- State ---

var safe: bool = false
var app: TunGoApp
var shell: AppView
var directory: String
var _started: bool = false
var data: TestData = TestData.new()
var _touch_from_mouse: bool
var _mouse_from_touch: bool
var _output: String

# --- Lifecycle ---

func _ready() -> void:
	safe = tests.safe and not SD.enabled
	if not safe:
		printerr("UI fixtures require -- --test-profile and disabled preference writes.")
		get_tree().quit(2)
		return
	_touch_from_mouse = Input.emulate_touch_from_mouse
	_mouse_from_touch = Input.emulate_mouse_from_touch
	get_window().mouse_passthrough = true
	get_window().gui_embed_subwindows = true
	_output = "res://temp/ui-review/user-stories/%d/%s" % [OS.get_process_id(), get_parent().name]
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--output="):
			_output = argument.trim_prefix("--output=")
	tests.suite_name = str(get_parent().name)
	tests.before_each = prepare
	tests.after_each = cleanup

# --- Public ---

func backend_executable() -> String:
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--fixture-backend="):
			return ProjectSettings.globalize_path(argument.trim_prefix("--fixture-backend="))
	if OS.has_feature("linux") and not OS.has_feature("android"):
		return ProjectSettings.globalize_path("res://temp/bin/linux/tungo-backend")
	if OS.has_feature("windows"):
		return ProjectSettings.globalize_path("res://temp/bin/windows/tungo-backend.exe")
	return ProjectSettings.globalize_path("res://temp/bin/tungo-backend")


func prepare() -> void:
	var parent: String = ProjectSettings.globalize_path("res://temp/ui-review")
	if not tests.check(DirAccess.make_dir_recursive_absolute(parent) == OK, "Prepare the isolated workspace"):
		return
	var path: String = parent.path_join("session-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if tests.check(DirAccess.make_dir_absolute(path) == OK, "Create a fresh session directory"):
		directory = path


func open(size: Vector2i = Vector2i(390, 844), executable: String = "") -> bool:
	if directory.is_empty():
		return false
	if not tests.check(not OS.has_feature("android") and not _started, "Use a fresh desktop process with an isolated service"):
		return false
	if executable.is_empty():
		executable = backend_executable()
	if not tests.check(FileAccess.file_exists(executable), "Build the native backend or specify --fixture-backend"):
		return false
	if not tests.check(await data.prepare(directory, get_tree()), "Prepare the isolated test data"):
		return false
	SD.preferences_path = directory.path_join("preferences.cfg")
	resize(size)
	app = APP.instantiate() as TunGoApp
	add_child(app)
	shell = app.get_node("AppView") as AppView
	tests.check(shell.nav_settings.disabled and shell.home.power.disabled and shell.home.profile.disabled, "Actions wait for the service on startup")
	_started = true
	VpnControl.start_backend(executable, directory)
	if not await until(func() -> bool: return not shell.nav_settings.disabled, "Startup enables navigation", 10.0):
		return false
	await frames()
	return true


func import_content(index: int) -> String:
	return FileAccess.get_file_as_string(directory.path_join("data/import-%d.json" % index))


func resize(size: Vector2i) -> void:
	get_window().size = Vector2i(Vector2(size) * VpnControl.display_scale())


func cleanup() -> void:
	SD.preferences_path = ""
	if is_instance_valid(app):
		app.queue_free()
		await frames()
	Input.emulate_touch_from_mouse = _touch_from_mouse
	Input.emulate_mouse_from_touch = _mouse_from_touch
	if _started:
		# Teardown only. The scenario has already finished.
		SB.vpn_shutdown_requested.emit()
		if not await until(func() -> bool: return not FileAccess.file_exists(directory.path_join("runtime/tungo-instance-lock.json")), "Service released its isolated endpoint", 8.0):
			return
	if not directory.is_empty():
		_remove_tree(directory)


func frames(count: int = 8) -> void:
	for _frame: int in count:
		await get_tree().process_frame


func until(condition: Callable, description: String, seconds: float = 5.0) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(seconds * 1000)
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.01).timeout
	return tests.check(condition.call(), description)


func can_press_center(control: Control) -> bool:
	if not control.is_visible_in_tree():
		return false
	var rect: Rect2 = control.get_global_rect()
	if not rect.has_area() or not get_viewport().get_visible_rect().has_point(rect.get_center()):
		return false
	var ancestor: Node = control.get_parent()
	while ancestor != null:
		if ancestor is Control:
			var parent_control: Control = ancestor as Control
			if parent_control.clip_contents and not parent_control.get_global_rect().has_point(rect.get_center()):
				return false
		ancestor = ancestor.get_parent()
	return true


func click(control: Control) -> void:
	if not tests.check(can_press_center(control), "The requested control is visible and reachable: " + str(control.name)):
		return
	var point: Vector2 = control.get_global_rect().get_center()
	move_pointer(point)
	for pressed: bool in [true, false]:
		pointer_button(point, pressed)
	await frames()


func pointer_button(point: Vector2, pressed: bool) -> void:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.pressed = pressed
	get_viewport().push_input(event, true)


func move_pointer(point: Vector2, held: bool = false) -> void:
	var event: InputEventMouseMotion = InputEventMouseMotion.new()
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	event.position = point
	event.global_position = point
	get_viewport().push_input(event, true)


func wheel_up(area: Control) -> void:
	var point: Vector2 = area.get_global_rect().get_center()
	for pressed: bool in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_WHEEL_UP
		event.factor = 8.0
		event.pressed = pressed
		get_viewport().push_input(event, true)
	await frames(2)


func key(code: Key, target: Viewport = null, command: bool = false) -> void:
	var viewport: Viewport = target if target != null else get_viewport()
	for pressed: bool in [true, false]:
		var event: InputEventKey = InputEventKey.new()
		event.keycode = code
		event.meta_pressed = command and OS.has_feature("macos")
		event.ctrl_pressed = command and not OS.has_feature("macos")
		event.pressed = pressed
		if viewport is Window and viewport != get_viewport():
			var window: Window = viewport as Window
			if window.is_embedded():
				# The owning viewport routes keys to its focused embedded window.
				get_viewport().push_input(event, true)
			else:
				event.window_id = window.get_window_id()
				Input.parse_input_event(event)
				Input.flush_buffered_events()
		else:
			viewport.push_input(event, true)
	await frames()


func choose(option: KitSelect, index: int) -> void:
	var popup: PopupPanel = option.choices_popup
	if DisplayServer.get_name() != "headless":
		get_window().grab_focus()
		if not await until(get_window().has_focus, "The fixture window has desktop focus"):
			return
	if not get_window().gui_embed_subwindows:
		popup.mouse_passthrough = true
	await click(option)
	if not tests.check(popup.visible, "The requested selector is open"):
		return
	var focused: int = maxi(0, option.selected)
	for _step: int in absi(focused - index):
		await key(KEY_DOWN if focused < index else KEY_UP, popup)
	await key(KEY_ENTER, popup)
	tests.check(option.selected == index, "The requested option is keyboard-reachable")


func menu_item(menu: MenuButton, index: int) -> bool:
	var popup: PopupMenu = menu.get_popup()
	if not popup.visible:
		await click(menu)
	return await _choose_item(popup, index)


func type_text(control: Control, text: String, replace: bool = false) -> void:
	await click(control)
	if replace:
		await key(KEY_A, null, true)
	for character: String in text:
		for pressed: bool in [true, false]:
			var event: InputEventKey = InputEventKey.new()
			event.unicode = character.unicode_at(0)
			event.keycode = KEY_ENTER if character == "\n" else KEY_NONE
			event.pressed = pressed
			get_viewport().push_input(event, true)
	await frames()


func touch_mode() -> void:
	Input.emulate_touch_from_mouse = true
	Input.emulate_mouse_from_touch = true


func tap(control: Control) -> void:
	if not tests.check(can_press_center(control), "The touch target is reachable: " + str(control.name)):
		return
	var point: Vector2 = control.get_global_rect().get_center()
	await _touch(point, true)
	await _touch(point, false)
	await frames()


func swipe(point: Vector2, distance: float = -96.0, release_in_motion: bool = false, direction: Vector2 = Vector2.DOWN) -> void:
	await _touch(point, true)
	for step: int in 8:
		var event: InputEventScreenDrag = InputEventScreenDrag.new()
		event.index = 0
		event.relative = direction * (distance / 8.0)
		event.position = point + direction * (distance * (step + 1) / 8.0)
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await get_tree().create_timer(0.02, true, false, true).timeout
	# End with the finger still, rather than a renderer-FPS-dependent fling.
	if not release_in_motion:
		await get_tree().create_timer(0.15, true, false, true).timeout
	await _touch(point + direction * distance, false)
	await frames()


func capture(label: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture-ui"):
		return
	if not tests.check(DisplayServer.get_name() != "headless", "Screenshots require a graphical renderer"):
		return
	# A restored/occluded native window may not schedule an automatic draw.
	# Render the current UI explicitly instead of waiting indefinitely for one.
	await get_tree().process_frame
	RenderingServer.force_draw()
	var result: Error = DirAccess.make_dir_recursive_absolute(_output)
	if tests.check(result == OK, "Screenshot directory is writable"):
		result = get_viewport().get_texture().get_image().save_png(_output.path_join(label + ".png"))
		tests.check(result == OK, "Capture visible UI: " + label)

# --- Private ---

func _remove_tree(path: String) -> void:
	for child: String in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(child))
	for child: String in DirAccess.get_files_at(path):
		tests.check(DirAccess.remove_absolute(path.path_join(child)) == OK, "Remove session file")
	tests.check(DirAccess.remove_absolute(path) == OK, "Remove session directory")


func _choose_item(popup: PopupMenu, index: int) -> bool:
	# Native popups, like the main fixture window, must not receive the real
	# desktop pointer while a synthetic keyboard selection is in progress.
	if not popup.is_embedded():
		popup.mouse_passthrough = true
	if not tests.check(popup.visible, "The requested menu is open"):
		return false
	popup.grab_focus()
	await frames()
	for _step: int in popup.item_count + 1:
		if popup.get_focused_item() == index:
			break
		await key(KEY_DOWN, popup)
	if tests.check(popup.get_focused_item() == index, "The requested menu item is keyboard-reachable (focused: %d)" % popup.get_focused_item()):
		await key(KEY_ENTER, popup)
		return true
	else:
		await key(KEY_ESCAPE, popup)
		return false


func _touch(point: Vector2, pressed: bool) -> void:
	if pressed:
		move_pointer(point)
		await frames(2)
	var event: InputEventScreenTouch = InputEventScreenTouch.new()
	event.index = 0
	event.position = point
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await frames(2)

class_name DesktopTray extends VpnTray

# --- Signals ---

signal action_requested(id: int)
signal availability_changed(available: bool)

# --- @onready ---

@onready var popup: PopupMenu = %Menu

# --- State ---

var available: bool = false
var _native: RefCounted
var _elapsed: float = 0.0
var _native_hidden: bool = false
var _restore_mode: Window.Mode = Window.MODE_WINDOWED

# --- Lifecycle ---

func _ready() -> void:
	popup.add_item("Открыть TunGo", 0)
	popup.add_item("Подключить", 1)
	popup.add_separator()
	popup.add_item("Выход", 2)
	popup.id_pressed.connect(_on_action_requested)
	set_process(false)
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.has("--test-profile") and not arguments.has("--test-tray"):
		return
	if OS.has_feature("android"):
		return
	if DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		visible = true
		if OS.has_feature("windows"):
			get_tree().create_timer(1.0).timeout.connect(check_windows_icon)
		else:
			_set_available(true)
	elif OS.has_feature("windows"):
		SB.journal_ui_event.emit("tray_unsupported", "APP", "Windows tray indicator unsupported")
	elif OS.has_feature("linux") and DisplayServer.get_name() != "headless":
		var extension: String = OS.get_executable_path().get_base_dir().path_join("linux_tray.gdextension")
		if OS.has_feature("editor"):
			extension = ProjectSettings.globalize_path("res://temp/bin/linux/linux_tray.gdextension")
		var status: GDExtensionManager.LoadStatus = GDExtensionManager.load_extension(extension)
		if status not in [GDExtensionManager.LOAD_STATUS_OK, GDExtensionManager.LOAD_STATUS_ALREADY_LOADED]:
			push_error("Could not load Linux tray: " + extension)
			return
		assert(ClassDB.class_exists("TunGoTray"), "Linux tray extension did not register TunGoTray")
		_native = ClassDB.instantiate("TunGoTray") as RefCounted
		if bool(_native.call("open", _icon_pixels())):
			set_process(true)
		else:
			_native = null


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < 0.05:
		return
	_elapsed = 0.0
	var event: Dictionary = _native.call("poll")
	_set_available(bool(event["available"]))
	var action: int = int(event["action"])
	if action >= 0:
		action_requested.emit(action)


func _exit_tree() -> void:
	if _native != null:
		_native.call("close")
		_native = null

# --- Handlers ---

func _on_action_requested(id: int) -> void:
	action_requested.emit(id)

# --- Public ---

func check_windows_icon() -> void:
	if not visible:
		return
	# Explorer can lose the icon on restart. A hidden icon may also have no rect.
	if not get_rect().has_area():
		SB.journal_ui_event.emit("tray_retry", "APP", "Retrying Windows tray icon registration")
		visible = false
		visible = true
	var located: bool = get_rect().has_area()
	if located and not available:
		SB.journal_ui_event.emit("tray_located", "APP", "Windows reported the tray icon position")
	elif not located:
		SB.journal_ui_event.emit("tray_unconfirmed", "APP", "Windows tray icon position unavailable")
	_set_available(located)


func present(view: VpnView, status: String) -> void:
	var previous_icon: Texture2D = icon
	super.present(view, status)
	var action: String = "Отключить" if view.snapshot.is_active() else "Подключить"
	var enabled: bool = view.synchronized and view.snapshot.state != Constants.ConnectionState.DISCONNECTING \
			and (view.snapshot.is_active() or view.can_connect_profile(SD.selected_profile_id))
	popup.set_item_text(1, action)
	popup.set_item_disabled(1, not enabled)
	if _native != null:
		if icon != previous_icon:
			_native.call("set_icon", _icon_pixels())
		_native.call("update", tooltip, action, enabled)


func hide_window(window: Window) -> bool:
	if window.mode != Window.MODE_MINIMIZED:
		_restore_mode = window.mode
	# Godot cannot hide its root Window. Unmap that native window on X11 instead.
	# Wayland has no general hide-toplevel request; retain normal minimization.
	if _native != null and DisplayServer.get_name() == "X11":
		_native_hidden = bool(_native.call("set_window_visible",
			DisplayServer.window_get_native_handle(DisplayServer.DISPLAY_HANDLE, window.get_window_id()),
			DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, window.get_window_id()), false))
		if _native_hidden:
			RenderingServer.viewport_set_update_mode(window.get_viewport_rid(), RenderingServer.VIEWPORT_UPDATE_DISABLED)
			return true
	window.mode = Window.MODE_MINIMIZED
	return false


func restore_window(window: Window) -> void:
	if _native_hidden:
		_native.call("set_window_visible",
			DisplayServer.window_get_native_handle(DisplayServer.DISPLAY_HANDLE, window.get_window_id()),
			DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, window.get_window_id()), true)
		RenderingServer.viewport_set_update_mode(window.get_viewport_rid(), RenderingServer.VIEWPORT_UPDATE_ALWAYS)
		_native_hidden = false
	if window.mode == Window.MODE_MINIMIZED:
		window.mode = _restore_mode
	window.grab_focus()

# --- Private ---

func _icon_pixels() -> PackedByteArray:
	var image: Image = icon.get_image()
	image.convert(Image.FORMAT_RGBA8)
	image.resize(32, 32, Image.INTERPOLATE_LANCZOS)
	return image.get_data()


func _set_available(value: bool) -> void:
	if available != value:
		available = value
		availability_changed.emit(value)

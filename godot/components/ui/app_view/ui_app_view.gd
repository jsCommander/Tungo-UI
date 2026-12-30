class_name AppView extends CanvasLayer

# --- Constants ---

const IMPORT_DIALOG: PackedScene = preload("res://components/ui/import_dialog/ui_import_dialog.tscn")
const PAGE_SCENES: Dictionary[Constants.Page, String] = {
	Constants.Page.HOME: "res://components/ui/pages/ui_home_page.tscn",
	Constants.Page.PROFILES: "res://components/ui/pages/ui_profiles_page.tscn",
	Constants.Page.SETTINGS: "res://components/ui/pages/ui_settings_page.tscn",
	Constants.Page.LOGS: "res://components/ui/pages/ui_journal_screen.tscn",
	Constants.Page.ABOUT: "res://components/ui/pages/ui_about_page.tscn",
	Constants.Page.APPEARANCE: "res://components/ui/pages/ui_appearance_page.tscn",
	Constants.Page.ROUTING: "res://components/ui/pages/ui_routing_page.tscn",
	Constants.Page.SOUND: "res://components/ui/pages/ui_sound_page.tscn",
	Constants.Page.ERROR_REPORTS: "res://components/ui/pages/ui_error_reports_page.tscn",
	Constants.Page.UPDATE: "res://components/ui/pages/ui_update_page.tscn",
}

# --- @onready ---

@onready var root: PanelContainer = %Root
@onready var background: ColorRect = %Background
@onready var dialog_manager: DialogManager = %DialogManager
@onready var audio: BaseAudioManager = %Audio
@onready var notice_overlay: AppNoticeOverlay = %ToastOverlay
@onready var nav_home: KitNavButton = %HomeNav
@onready var nav_profiles: KitNavButton = %ProfilesNav
@onready var nav_logs: KitNavButton = %LogsNav
@onready var nav_settings: KitNavButton = %SettingsNav
@onready var layout: BoxContainer = %Layout
@onready var navigation: BoxContainer = %Navigation
@onready var navigation_panel: PanelContainer = %NavigationPanel
@onready var workspace: VBoxContainer = %Workspace
@onready var page_scroll: ScrollContainer = %Content
@onready var scroll_lane: KitPageScroll = %ScrollLane
@onready var page_header: HBoxContainer = %PageHeader
@onready var page_title: Label = %PageTitle
@onready var back: Button = %Back
@onready var profiles_import: Button = %ProfilesImport
@onready var page_slot: VBoxContainer = %PageSlot

# --- State ---

var home: HomePage
var settings_page: SettingsPage
var reports_page: ErrorReportsPage
var appearance_page: AppearancePage
var profiles_page: ProfilesPage
var journal_screen: JournalScreen
var routing_page: RoutingPage
var sound_page: SoundPage
var about_page: AboutPage
var update_page: UpdatePage
var _updates: ReleaseUpdates = ReleaseUpdates.new()
var _pages: Dictionary[Constants.Page, Control] = {}
var _page: Constants.Page = Constants.Page.HOME
var _density: Constants.UiDensity = Constants.UiDensity.REGULAR
var _view: VpnView = VpnView.new()
var _frame: StyleBoxEmpty = StyleBoxEmpty.new()
var _keyboard_navigation: bool = false
var _outlined_button: BaseButton
var _pending_update: String = ""

# --- Lifecycle ---

func _enter_tree() -> void:
	get_window().theme = SD.current_theme()


func _ready() -> void:
	root.add_theme_stylebox_override("panel", _frame)
	get_window().go_back_requested.connect(_on_go_back_requested)
	get_window().content_scale_size = Vector2i.ZERO
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	get_viewport().size_changed.connect(_on_viewport_resized)
	get_viewport().gui_focus_changed.connect(_on_focus_changed)
	root.resized.connect(_on_viewport_resized)
	workspace.item_rect_changed.connect(_position_notice)
	navigation_panel.item_rect_changed.connect(_position_notice)
	nav_home.pressed.connect(show_page.bind(Constants.Page.HOME))
	nav_profiles.pressed.connect(show_page.bind(Constants.Page.PROFILES))
	nav_logs.pressed.connect(show_page.bind(Constants.Page.LOGS))
	nav_settings.pressed.connect(show_page.bind(Constants.Page.SETTINGS))
	back.pressed.connect(_on_go_back_requested)
	profiles_import.pressed.connect(_on_import_requested)
	dialog_manager.visibility_changed.connect(_on_modal_visibility_changed)
	notice_overlay.update_requested.connect(_on_update_requested)
	notice_overlay.alert.presentation_changed.connect(_on_notice_changed)
	SB.sfx_play_requested.connect(audio.play_sfx)
	SD.sfx_mute_changed.connect(audio.set_sfx_muted)
	audio.set_sfx_muted(SD.sfx_muted)
	SB.vpn_state_changed.connect(present)
	SB.connection_changed.connect(_on_connection_changed)
	SB.profiles_changed.connect(_on_profiles_changed)
	SB.routing_changed.connect(_on_routing_changed)
	SB.journal_changed.connect(_on_journal_changed)
	SD.appearance_changed.connect(apply_appearance)
	SD.language_changed.connect(_present_navigation)
	apply_appearance()
	present(VpnControl.view)
	show_page(Constants.Page.HOME)


func _input(event: InputEvent) -> void:
	if not event.is_pressed():
		return
	if event is InputEventMouseButton or event is InputEventScreenTouch:
		_keyboard_navigation = false
	elif event is InputEventKey and event.keycode in [KEY_TAB, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		_keyboard_navigation = true
	else:
		return
	_on_focus_changed(get_viewport().gui_get_focus_owner())

# --- Handlers ---

func _on_focus_changed(control: Control) -> void:
	if is_instance_valid(_outlined_button):
		_outlined_button.remove_theme_stylebox_override("focus")
	_outlined_button = null
	if _keyboard_navigation and control is BaseButton:
		_outlined_button = control
		_outlined_button.add_theme_stylebox_override("focus", root.theme.get_stylebox("keyboard_focus", "Button"))


func _on_go_back_requested() -> void:
	if dialog_manager.is_open:
		dialog_manager.close_dialog()
	elif _page == Constants.Page.HOME:
		SB.app_close_requested.emit()
	else:
		show_page(Constants.Page.SETTINGS if _is_settings_child() else Constants.Page.HOME)


func _on_modal_visibility_changed() -> void:
	var active: bool = dialog_manager.is_open
	if not active:
		_show_pending_update.call_deferred()
	page_scroll.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if active else Control.FOCUS_BEHAVIOR_INHERITED
	navigation.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if active else Control.FOCUS_BEHAVIOR_INHERITED
	if home != null:
		home.set_tracking(_page == Constants.Page.HOME and not active)


func _on_import_requested() -> void:
	if dialog_manager.is_open:
		return
	SB.journal_ui_event.emit("profile_import_opened", "PROFILES", "Profile import opened")
	dialog_manager.open_dialog(IMPORT_DIALOG, {})


func _on_notice_changed(active: bool) -> void:
	if not active and not _pending_update.is_empty():
		_show_pending_update.call_deferred()


func _on_update_requested() -> void:
	show_page(Constants.Page.UPDATE, true)


func _on_connection_changed(next: VpnView) -> void:
	notice_overlay.present_status(next, _page == Constants.Page.ROUTING)
	if home != null:
		home.present_connection(next)
	if profiles_page != null:
		profiles_page.present_connection(next)


func _on_profiles_changed(next: VpnView) -> void:
	if home != null:
		home.present_view(next)
	if profiles_page != null:
		profiles_page.present(next)


func _on_routing_changed(next: VpnView) -> void:
	notice_overlay.present_status(next, _page == Constants.Page.ROUTING)
	if routing_page != null:
		routing_page.present(next)


func _on_journal_changed(next: VpnView) -> void:
	notice_overlay.present_status(next, _page == Constants.Page.ROUTING)
	if journal_screen != null:
		journal_screen.present(next)


func _on_viewport_resized() -> void:
	var window_width: float = get_viewport().get_visible_rect().size.x
	var density: Constants.UiDensity = Constants.density_for_width(window_width)
	var compact: bool = density == Constants.UiDensity.COMPACT
	if density != _density:
		if compact:
			navigation_panel.add_to_group(KitSelect.POPUP_BOTTOM_BAR_GROUP)
		else:
			navigation_panel.remove_from_group(KitSelect.POPUP_BOTTOM_BAR_GROUP)
		_density = density
	_frame.content_margin_left = 10.0 if compact else 0.0
	_frame.content_margin_right = _frame.content_margin_left
	_frame.content_margin_top = 6.0 if compact else 0.0
	_frame.content_margin_bottom = 10.0 if compact else 0.0
	layout.vertical = compact
	layout.add_theme_constant_override("separation", 8 if compact else 0)
	layout.move_child(navigation_panel, -1 if compact else 0)
	navigation_panel.theme_type_variation = &"KitBarePanel" if compact else &"KitSidebar"
	navigation_panel.custom_minimum_size.x = 0.0 if compact else clampf(window_width * 0.23, 154.0, 256.0)
	navigation.vertical = not compact
	nav_home.apply_density(_density)
	nav_settings.apply_density(_density)
	nav_profiles.visible = not compact
	nav_logs.visible = not compact
	KitControlSize.present_icon_action(profiles_import, compact)
	page_scroll.theme_type_variation = &"" if compact else &"KitDesktopPage"
	scroll_lane.apply_density(_density)
	if home != null:
		home.apply_density(_density)
	if settings_page != null:
		settings_page.apply_density(_density)
	if journal_screen != null:
		journal_screen.apply_density(_density)
	_present_navigation()
	_position_notice.call_deferred()

# --- Public ---

func show_page(page: Constants.Page, from_notice: bool = false) -> void:
	var entering: bool = page != _page
	var screen: Control = _pages.get(page)
	if screen == null:
		screen = _mount_page(page)
		if screen == null:
			return
	if entering:
		_pages[_page].hide()
		_page = page
		page_scroll.scroll_vertical = 0
		var page_name: String = Constants.Page.keys()[page]
		SB.journal_ui_event.emit("page_" + page_name.to_lower(), "NAVIGATION", "Opened " + page_name.capitalize())
	screen.show()
	notice_overlay.present_status(_view, page == Constants.Page.ROUTING)
	_present_navigation()
	_position_notice.call_deferred()
	if page == Constants.Page.LOGS:
		journal_screen.open()
	elif page == Constants.Page.ROUTING:
		page_scroll.scroll_vertical = 0
	elif page == Constants.Page.UPDATE and entering:
		_pending_update = ""
		notice_overlay.clear_update()
		if not from_notice:
			_updates.open()


func apply_appearance() -> void:
	var next_theme: Theme = SD.current_theme()
	root.theme = next_theme
	get_window().theme = next_theme
	_on_focus_changed(get_viewport().gui_get_focus_owner())
	notice_overlay.theme = next_theme
	background.color = next_theme.get_color("background", "App")
	dialog_manager.apply_theme(next_theme, next_theme.get_color("modal_dim", "App"))
	if journal_screen != null:
		journal_screen.apply_theme(next_theme)
	if home != null:
		home.refresh_appearance()
	var display_scale: float = SD.ui_scale * VpnControl.display_scale()
	get_window().content_scale_factor = display_scale
	get_window().min_size = Vector2i(Vector2(320, 480) * display_scale)
	_on_viewport_resized()


func present(next: VpnView) -> void:
	_view = next
	# Keep local diagnostics and exit available if startup fails.
	var starting: bool = not next.received and next.sync_message.is_empty()
	nav_settings.disabled = starting
	nav_profiles.disabled = not next.received
	nav_logs.disabled = starting
	if reports_page != null:
		reports_page.present(next)
	profiles_import.disabled = not next.synchronized
	notice_overlay.present_status(next, _page == Constants.Page.ROUTING)
	if home != null:
		home.present_view(next)
	if profiles_page != null:
		profiles_page.present(next)
	if journal_screen != null:
		journal_screen.present(next)
	if routing_page != null:
		routing_page.present(next)
	if next.synchronized and update_page == null:
		var api: VpnApiClient = VpnControl.release_update_api()
		if api != null:
			check_startup_update(api)


func check_startup_update(api: VpnApiClient) -> void:
	var version: String = await _updates.check_at_startup(api)
	if not version.is_empty() and _page != Constants.Page.UPDATE:
		_pending_update = version
		_show_pending_update()

# --- Private ---

func _show_pending_update() -> void:
	if _pending_update.is_empty() or dialog_manager.is_open or notice_overlay.alert.visible:
		return
	notice_overlay.show_update(_pending_update)
	_pending_update = ""


func _mount_page(page: Constants.Page) -> Control:
	var path: String = PAGE_SCENES[page]
	var packed: PackedScene = load(path) as PackedScene
	if packed == null:
		Log.log_error(name, "Could not load page scene: " + path)
		return null
	var scene_root: Node = packed.instantiate()
	var screen: Control = scene_root as Control
	if screen == null:
		scene_root.free()
		Log.log_error(name, "Page scene root must be a Control: " + path)
		return null
	screen.hide()
	screen.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_slot.add_child(screen)
	_pages[page] = screen
	match page:
		Constants.Page.HOME:
			home = screen as HomePage
			home.dialog_manager = dialog_manager
			home.import_requested.connect(_on_import_requested)
			home.apply_density(_density)
			home.present_view(_view)
		Constants.Page.PROFILES:
			profiles_page = screen as ProfilesPage
			profiles_page.dialog_manager = dialog_manager
			profiles_page.present(_view)
		Constants.Page.SETTINGS:
			settings_page = screen as SettingsPage
			settings_page.dialog_manager = dialog_manager
			settings_page.page_requested.connect(show_page)
			settings_page.apply_density(_density)
		Constants.Page.LOGS:
			journal_screen = screen as JournalScreen
			journal_screen.dialog_manager = dialog_manager
			journal_screen.apply_density(_density)
			journal_screen.apply_theme(root.theme)
			journal_screen.present(_view)
		Constants.Page.ABOUT:
			about_page = screen as AboutPage
		Constants.Page.APPEARANCE:
			appearance_page = screen as AppearancePage
		Constants.Page.ROUTING:
			routing_page = screen as RoutingPage
			routing_page.back_requested.connect(show_page.bind(Constants.Page.SETTINGS))
			routing_page.present(_view)
		Constants.Page.SOUND:
			sound_page = screen as SoundPage
		Constants.Page.ERROR_REPORTS:
			reports_page = screen as ErrorReportsPage
			reports_page.present(_view)
			SB.reports_changed.connect(reports_page.present)
		Constants.Page.UPDATE:
			update_page = screen as UpdatePage
			update_page.configure(_updates)
	return screen


func _is_settings_child() -> bool:
	return _page in [Constants.Page.ABOUT, Constants.Page.APPEARANCE, Constants.Page.ROUTING, Constants.Page.SOUND, Constants.Page.ERROR_REPORTS, Constants.Page.UPDATE] \
		or (_density == Constants.UiDensity.COMPACT and _page in [Constants.Page.PROFILES, Constants.Page.LOGS])


func _present_navigation() -> void:
	var is_home: bool = _page == Constants.Page.HOME
	var compact: bool = _density == Constants.UiDensity.COMPACT
	var nested: bool = _is_settings_child()
	nav_home.set_current(is_home)
	nav_profiles.set_current(_page == Constants.Page.PROFILES and not compact)
	nav_logs.set_current(_page == Constants.Page.LOGS and not compact)
	nav_settings.set_current(_page == Constants.Page.SETTINGS or nested)
	page_header.visible = not is_home and _page != Constants.Page.ROUTING
	back.visible = nested and _page != Constants.Page.ROUTING
	page_title.text = Constants.PAGE_NAMES[_page]
	profiles_import.visible = _page == Constants.Page.PROFILES
	scroll_lane.set_enabled(_page != Constants.Page.LOGS and (not is_home or not compact))
	if home != null:
		home.set_tracking(is_home and not dialog_manager.is_open)


func _position_notice() -> void:
	if _density != Constants.UiDensity.COMPACT:
		notice_overlay.set_area(get_viewport().get_visible_rect(), _density)
		return
	var area: Rect2 = workspace.get_global_rect()
	area.end = Vector2(area.end.x, navigation_panel.global_position.y)
	notice_overlay.set_area(area, _density)

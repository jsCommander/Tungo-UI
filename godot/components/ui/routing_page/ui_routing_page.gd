class_name RoutingPage extends VBoxContainer

# --- Constants ---

const APP_ROW: PackedScene = preload("res://components/ui/routing_app_row/ui_routing_app_row.tscn")

# --- Signals ---

signal back_requested
signal settings_requested(settings: AppRoutingSettings, reset: bool)
signal catalog_requested
signal scroll_reset_requested

# --- @onready ---

@onready var back: Button = %Back
@onready var title: Label = %Title
@onready var overview: VBoxContainer = %Overview
@onready var app_rules: VBoxContainer = %AppRules
@onready var preset_toggle: KitSwitch = %PresetToggle
@onready var ip_route_toggle: KitSwitch = %IPRouteToggle
@onready var choose_apps: Button = %ChooseApps
@onready var status: AppAlert = %RoutingStatus
@onready var reset_button: Button = %ResetRouting
@onready var list_tools: VBoxContainer = %ListTools
@onready var search: LineEdit = %Search
@onready var list_actions: MenuButton = %ListActions
@onready var feedback: VBoxContainer = %Feedback
@onready var catalog_feedback: VBoxContainer = %CatalogFeedback
@onready var refresh: Button = %Refresh
@onready var catalog_status: AppAlert = %CatalogStatus
@onready var rows: VBoxContainer = %AppRows
@onready var empty: Label = %Empty

# --- State ---

var _view: VpnView = VpnView.new()
var _apps: Array[RoutingApp] = []
var _installed: Dictionary[String, RoutingApp] = {}
var _preset: Dictionary[String, RoutingApp] = {}
var _catalog_loaded: bool = false
var _catalog_loading: bool = false
var _catalog_message: String = ""
var _catalog_revision: int = 0
var _selecting: bool = false
var _saving: bool = false
var _rows_signature: String = ""
var _include_system: bool = false

# --- Lifecycle ---

func _ready() -> void:
	back.pressed.connect(_on_back)
	preset_toggle.toggled.connect(_on_preset_toggled)
	ip_route_toggle.toggled.connect(_on_ip_route_toggled)
	choose_apps.pressed.connect(_on_choose_apps)
	search.text_changed.connect(_on_search)
	list_actions.get_popup().add_check_item("Системные приложения", 0)
	list_actions.get_popup().add_item("Обновить список", 1)
	list_actions.get_popup().id_pressed.connect(_on_list_action)
	refresh.pressed.connect(_on_refresh)
	reset_button.pressed.connect(_on_reset_routing)
	_render()

# --- Handlers ---

func _on_back() -> void:
	if _selecting:
		open()
	else:
		back_requested.emit()


func _on_choose_apps() -> void:
	_selecting = true
	search.text = ""
	scroll_reset_requested.emit()
	_render()


func _on_search(_query: String) -> void:
	_render_rows()


func _on_list_action(id: int) -> void:
	if id == 0:
		_include_system = not _include_system
	else:
		catalog_requested.emit()
	_render()


func _on_refresh() -> void:
	catalog_requested.emit()


func _on_preset_toggled(enabled: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.ru_preset = enabled
	_save(next)


func _on_ip_route_toggled(enabled: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.ip_route_preset = enabled
	_save(next)


func _on_bypass_requested(package_id: String, chosen: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.set_personal(package_id, chosen)
	_save(next)


func _on_reset_requested(package_id: String) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.set_personal(package_id, false)
	_save(next)


func _on_reset_routing() -> void:
	var next: AppRoutingSettings = AppRoutingSettings.new()
	next.revision = _view.routing.settings.revision
	_save(next, true)

# --- Public ---

func open() -> void:
	_selecting = false
	search.text = ""
	scroll_reset_requested.emit()
	_render()
	if _view.routing.supported and not _catalog_loaded and not _catalog_loading:
		catalog_requested.emit()


func present(view: VpnView) -> void:
	_view = view
	if not view.routing.supported:
		_selecting = false
	_preset.clear()
	for app: RoutingApp in view.routing.preset:
		_preset[app.package_id] = app
	_render()


func present_catalog(apps: Array[RoutingApp], loaded: bool, loading: bool, message: String) -> void:
	_apps = apps
	_catalog_loaded = loaded
	_catalog_loading = loading
	_catalog_message = message
	_catalog_revision += 1
	_installed.clear()
	for app: RoutingApp in apps:
		_installed[app.package_id] = app
	_render()


func finish_save(_message: String) -> void:
	_saving = false
	_render()

# --- Private ---

func _save(settings: AppRoutingSettings, reset: bool = false) -> void:
	_saving = true
	_render()
	settings_requested.emit(settings, reset)


func _editable() -> bool:
	return _view.synchronized and _view.routing.supported and _view.routing.error == null and not _saving


func _render() -> void:
	var routing: AppRoutingView = _view.routing
	var editable: bool = _editable()
	title.text = "Свои приложения" if _selecting else "Маршрутизация"
	back.tooltip_text = "Назад к маршрутизации" if _selecting else "Назад в настройки"
	back.accessibility_name = back.tooltip_text
	overview.visible = not _selecting
	app_rules.visible = routing.supported
	list_tools.visible = _selecting
	rows.visible = routing.supported
	var menu: PopupMenu = list_actions.get_popup()
	menu.set_item_checked(0, _include_system)
	menu.set_item_disabled(1, _catalog_loading or not _view.synchronized)
	preset_toggle.set_pressed_no_signal(routing.settings.ru_preset)
	preset_toggle.disabled = not editable
	ip_route_toggle.set_pressed_no_signal(routing.settings.ip_route_preset)
	ip_route_toggle.disabled = not _view.synchronized or routing.error != null or _saving
	choose_apps.disabled = not routing.supported
	refresh.disabled = _catalog_loading or not _view.synchronized
	reset_button.visible = routing.error != null
	reset_button.disabled = not _view.synchronized or _saving
	var message: String = ""
	var code: int = Constants.ErrorCode.NONE
	var kind: Constants.AlertKind = Constants.AlertKind.INFO
	if not _view.synchronized and not _view.sync_message.is_empty():
		message = _view.sync_message
		code = VpnPresentation.connection_error_code(_view)
		kind = Constants.AlertKind.WARNING
	elif not _view.received:
		message = "Ожидаем данные от VPN-службы…"
	elif routing.error != null:
		code = routing.error.code
		message = VpnPresentation.error_message(code)
		kind = Constants.AlertKind.ERROR
	elif _view.snapshot.state == Constants.ConnectionState.ERROR and _view.snapshot.last_error != null:
		code = _view.snapshot.last_error.code
		message = tr("VPN не подключён. %s") % VpnPresentation.error_message(code)
		kind = Constants.AlertKind.ERROR
	elif _saving:
		message = "Сохранение…"
	elif routing.pending:
		message = "Применяем изменения…"
	status.present(message, kind, false, code)
	feedback.visible = status.visible or reset_button.visible
	catalog_status.present("Загрузка приложений…" if _catalog_loading else _catalog_message, Constants.AlertKind.INFO if _catalog_loading else Constants.AlertKind.ERROR, false)
	catalog_feedback.visible = routing.supported and catalog_status.visible
	refresh.visible = not _catalog_loading and not _catalog_message.is_empty()
	_render_rows()


func _render_rows() -> void:
	var settings: AppRoutingSettings = _view.routing.settings
	var signature: String = str([settings.to_wire(), _selecting, _editable(), _catalog_revision, search.text, _include_system])
	if signature == _rows_signature:
		return
	_rows_signature = signature
	for child: Node in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	var candidates: Array[RoutingApp] = []
	if _selecting:
		candidates.assign(_apps)
	else:
		var ids: Array[String] = settings.bypass_packages.duplicate()
		ids.append_array(settings.vpn_packages)
		for id: String in ids:
			var app: RoutingApp = _installed.get(id, _preset.get(id)) as RoutingApp
			if app == null:
				app = RoutingApp.new()
				app.package_id = id
				app.name = id
			candidates.append(app)
	var query: String = search.text.strip_edges().to_lower()
	for app: RoutingApp in candidates:
		var chosen: bool = settings.bypass_packages.has(app.package_id)
		var keep_in_vpn: bool = settings.vpn_packages.has(app.package_id)
		if _selecting:
			if not app.installed or (not app.launchable and not _include_system and not chosen and not keep_in_vpn):
				continue
			if not query.is_empty() and not (app.name + " " + app.package_id).to_lower().contains(query):
				continue
		var row: RoutingAppRow = APP_ROW.instantiate() as RoutingAppRow
		row.bypass_requested.connect(_on_bypass_requested)
		row.reset_requested.connect(_on_reset_requested)
		rows.add_child(row)
		var explanation: String = "Также в российском наборе" if _preset.has(app.package_id) else ""
		if keep_in_vpn:
			explanation = "Личное правило: через VPN"
		elif _catalog_loaded and not app.installed:
			explanation = "Не установлено"
		row.configure(app, chosen, keep_in_vpn, _editable(), explanation)
	empty.visible = _selecting and rows.get_child_count() == 0 and _catalog_loaded
	empty.text = "Ничего не найдено." if not query.is_empty() else "Нет доступных приложений."

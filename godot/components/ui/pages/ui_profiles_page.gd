class_name ProfilesPage extends KitSection

# --- Constants ---

const PROFILE_ROW: PackedScene = preload("res://components/ui/profile_row/ui_profile_row.tscn")
const IMPORT_DIALOG: PackedScene = preload("res://components/ui/import_dialog/ui_import_dialog.tscn")
const CONFIRM_DIALOG: PackedScene = preload("res://components/ui/confirm_dialog/ui_confirm_dialog.tscn")

# --- @onready ---

@onready var profile_rows: VBoxContainer = %ProfileRows
@onready var profiles_empty: Label = %ProfilesEmpty

# --- State ---

var dialog_manager: DialogManager

# --- Handlers ---

func _on_profile_edit_requested(profile: ProfileInfo) -> void:
	if not dialog_manager.is_open:
		dialog_manager.open_dialog(IMPORT_DIALOG, {"profile": profile})


func _on_profile_delete_requested(profile: ProfileInfo) -> void:
	if dialog_manager.is_open:
		return
	var title: String = tr("Удалить профиль «%s»?") % profile.name
	var result: Dictionary = await dialog_manager.open_dialog(CONFIRM_DIALOG, {"title": title})
	if result.get("confirmed", false):
		SB.profile_delete_requested.emit(profile.id)

# --- Public ---

func present(view: VpnView) -> void:
	profiles_empty.visible = view.profiles.is_empty()
	profiles_empty.text = "Пока нет профилей. Добавьте JSON-конфигурацию." if view.received else "Загружаем профили…"
	for child: Node in profile_rows.get_children():
		profile_rows.remove_child(child)
		child.queue_free()
	for profile: ProfileInfo in view.profiles:
		var row: ProfileRow = PROFILE_ROW.instantiate() as ProfileRow
		row.edit_requested.connect(_on_profile_edit_requested)
		row.delete_requested.connect(_on_profile_delete_requested)
		profile_rows.add_child(row)
		var active: bool = not profile.id.is_empty() and profile.id == view.active_profile_id()
		row.configure(profile, not view.synchronized, active)


func present_connection(view: VpnView) -> void:
	for index: int in view.profiles.size():
		var row: ProfileRow = profile_rows.get_child(index) as ProfileRow
		var profile: ProfileInfo = view.profiles[index]
		row.configure(profile, not view.synchronized, not profile.id.is_empty() and profile.id == view.active_profile_id())

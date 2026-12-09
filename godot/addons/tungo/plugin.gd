@tool
extends EditorPlugin

# --- Constants ---

const ANDROID_EXPORT: Script = preload("res://addons/tungo/export_plugin.gd")

# --- State ---

var _exporter: EditorExportPlugin

# --- Lifecycle ---

func _enter_tree() -> void:
	_exporter = ANDROID_EXPORT.new()
	add_export_plugin(_exporter)


func _exit_tree() -> void:
	remove_export_plugin(_exporter)
	_exporter = null

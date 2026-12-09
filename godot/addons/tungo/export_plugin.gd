@tool
extends EditorExportPlugin

# --- Lifecycle ---

func _get_name() -> String:
	return "TunGoPlatform"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
	return PackedStringArray(["res://addons/tungo/tungo.aar"])

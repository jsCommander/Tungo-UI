@tool
extends EditorExportPlugin

# --- Lifecycle ---

func _get_name() -> String:
	return "TunGoPlatform"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
	return PackedStringArray(["res://addons/tungo/tungo.aar"])


func _get_android_manifest_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	if OS.get_environment("TUNGO_ANDROID_UPDATE_CHANNEL") == "github":
		return "<uses-permission android:name=\"android.permission.REQUEST_INSTALL_PACKAGES\" />"
	return ""

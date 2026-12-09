extends SceneTree

# --- Lifecycle ---

func _initialize() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if arguments.size() != 2 or arguments[0] != "--test-profile":
		printerr("Use -- --test-profile OUTPUT to extract bundled engine notices.")
		quit(1)
		return
	var file: FileAccess = FileAccess.open(arguments[1], FileAccess.WRITE)
	if file == null:
		printerr("Cannot write engine notices.")
		quit(1)
		return
	file.store_string("Godot Engine\n" + Engine.get_license_text() + "\n\n")
	var licenses: Dictionary = Engine.get_license_info()
	for license_name: String in licenses:
		file.store_string(license_name + "\n" + str(licenses[license_name]) + "\n\n")
	file.store_string(str(Engine.get_copyright_info()) + "\n")
	file.close()
	quit()

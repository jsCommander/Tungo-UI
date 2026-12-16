@tool
class_name KitExternalLink extends KitControlSize

# --- Exports ---

@export var url: String = "":
	set(value):
		url = value
		tooltip_text = url


# --- Handlers ---

func _on_pressed() -> void:
	var result: Error = OS.shell_open(url)
	if result != OK:
		Log.log_warn("KitExternalLink", "Could not open %s: %s" % [url, error_string(result)])

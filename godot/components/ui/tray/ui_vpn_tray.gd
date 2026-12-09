class_name VpnTray extends StatusIndicator

# --- Constants ---

const SLEEP: Texture2D = preload("res://assets/ui/tray/sleep.png")
const CHILL: Texture2D = preload("res://assets/ui/tray/chill.png")
const GRUMPY: Texture2D = preload("res://assets/ui/tray/grumpy.png")

# --- Public ---

func present(view: VpnView, status: String) -> void:
	var link_failed: bool = not view.synchronized and not view.sync_message.is_empty()
	var next: Texture2D = SLEEP
	if link_failed or view.snapshot.state == Constants.ConnectionState.ERROR:
		next = GRUMPY
	elif view.snapshot.state == Constants.ConnectionState.CONNECTED:
		next = CHILL
	if icon != next:
		icon = next
	tooltip = "TunGo · " + status
	if link_failed:
		tooltip += "\n" + view.sync_message

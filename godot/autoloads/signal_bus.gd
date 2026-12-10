extends BaseSignalBus

# --- Signals ---

signal connection_requested(profile_id: String)
signal disconnection_requested
signal profile_file_requested(path: String, profile_name: String)
signal profile_import_requested(content: String, profile_name: String)
signal profile_delete_requested(profile_id: String)
signal vpn_changed(view: VpnView)
signal operation_finished(message: String)
signal ui_event(component: String, message: String)
signal local_logs_changed
signal logs_exported(message: String, kind: Constants.AlertKind)
signal journal_received(page: JournalPage)
signal journal_query_failed(query: JournalQuery, message: String)
signal journal_export_ready(content: String, message: String)
signal routing_requested(settings: AppRoutingSettings, reset: bool)
signal routing_saved(message: String)
signal app_catalog_requested
signal app_catalog_changed

# --- Lifecycle ---

func _ready() -> void:
	# Import requests contain secrets. Never enable reflective payload tracing.
	is_debug_mode = false
	super._ready()

class_name CheckValue extends Node

# --- Constants ---

const ROW_COLORS: Array[StringName] = [&"", &"log_core", &"log_warn", &"log_error"]

# --- Exports ---

@export var caption_text: String
@export var pending_accessibility_name: String

# --- @onready ---

@onready var caption: Label = %Caption
@onready var result: Label = %Result
@onready var outcome: VBoxContainer = %Outcome
@onready var status: Label = %Status
@onready var spinner: Control = %Spinner

# --- Lifecycle ---

func _ready() -> void:
	caption.text = caption_text
	spinner.accessibility_name = pending_accessibility_name

# --- Public ---

func add_to_grid(grid: GridContainer) -> void:
	for cell: Control in [caption, outcome, result]:
		cell.reparent(grid, false)


func apply_compact_layout(compact: bool) -> void:
	# On narrow screens the byte count sits above the verdict in the same cell.
	if compact and result.get_parent() != outcome:
		result.reparent(outcome, false)
		outcome.move_child(result, 0)
	elif not compact and result.get_parent() == outcome:
		var grid: Node = outcome.get_parent()
		result.reparent(grid, false)
		grid.move_child(result, outcome.get_index() + 1)
	result.visible = not compact or not result.text.is_empty()
	for label: Label in [caption, result, status]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if compact else TextServer.AUTOWRAP_OFF


func present(status_text: String, pending: bool, detail: String = "", tone: Constants.AlertKind = Constants.AlertKind.INFO, data_text: String = "") -> void:
	result.text = "" if pending else data_text
	result.tooltip_text = detail
	result.visible = result.get_parent() != outcome or not result.text.is_empty()
	status.text = "" if pending else status_text
	status.visible = not pending
	outcome.tooltip_text = detail
	var row_tone: Constants.AlertKind = Constants.AlertKind.WARNING if pending else tone
	var color_name: StringName = ROW_COLORS[row_tone]
	for label: Label in [caption, result, status]:
		if color_name.is_empty():
			label.remove_theme_color_override("font_color")
		else:
			label.add_theme_color_override("font_color", label.get_theme_color(color_name, "AppDarkJournal"))
	spinner.modulate = spinner.get_theme_color("log_warn", "AppDarkJournal")
	spinner.visible = pending


func present_download(probe: VpnAvailability.Download, waiting_text: String, pending: bool, detail: String) -> void:
	if probe == null:
		var tone: Constants.AlertKind = Constants.AlertKind.INFO if detail.is_empty() else Constants.AlertKind.ERROR
		present(waiting_text, pending, detail, tone)
		return
	var tone: Constants.AlertKind = Constants.AlertKind.SUCCESS if probe.state == "ok" else Constants.AlertKind.ERROR
	present(VpnPresentation.transfer_status(probe), pending, detail, tone, VpnPresentation.transfer_progress(probe))

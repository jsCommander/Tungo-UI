class_name CheckValue extends Node

# --- Constants ---

const ROW_COLORS: Array[StringName] = [&"", &"log_core", &"log_warn", &"log_error"]

# --- Exports ---

@export var caption_text: String
@export var pending_accessibility_name: String

# --- @onready ---

@onready var caption: Label = %Caption
@onready var result: Label = %Result
@onready var outcome: MarginContainer = %Outcome
@onready var spinner: Control = %Spinner

# --- Lifecycle ---

func _ready() -> void:
	caption.text = caption_text
	spinner.accessibility_name = pending_accessibility_name

# --- Public ---

func add_to_grid(grid: GridContainer) -> void:
	for cell: Control in [caption, outcome]:
		cell.reparent(grid, false)


func present(text: String, pending: bool, detail: String = "", tone: Constants.AlertKind = Constants.AlertKind.INFO) -> void:
	result.text = text
	result.visible = not pending
	outcome.tooltip_text = detail
	var row_tone: Constants.AlertKind = Constants.AlertKind.WARNING if pending else tone
	var color_name: StringName = ROW_COLORS[row_tone]
	for label: Label in [caption, result]:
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
	present(VpnPresentation.download_result(probe), pending, detail, tone)

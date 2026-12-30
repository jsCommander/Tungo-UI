extends BaseDialog

# --- Constants ---

const COPY_PERIODS: Array[Constants.JournalExportPeriod] = [
	Constants.JournalExportPeriod.HOUR,
	Constants.JournalExportPeriod.LAST_SESSION,
	Constants.JournalExportPeriod.APP_START,
	Constants.JournalExportPeriod.SIX_HOURS,
]

# --- @onready ---

@onready var period_field: KitSelectField = %Period
@onready var title: Label = %Title
@onready var panel: DialogPanel = %Panel
@onready var note: Label = %Note
@onready var inline_choices: PanelContainer = %InlineChoices
@onready var download: Button = %Download
@onready var copy: Button = %Copy
@onready var close: Button = %Close

# --- Lifecycle ---

func _ready() -> void:
	var period: KitSelect = period_field.select
	period.popup_top_limit = close
	period.inline_choices_requested.connect(_on_inline_choices_requested)
	period.inline_choices_closed.connect(note.show)
	period.item_selected.connect(_on_period_selected)
	download.pressed.connect(_on_export)
	copy.pressed.connect(_on_export)
	close.pressed.connect(_on_close)

# --- Handlers ---

func _on_period_selected(_index: int) -> void:
	match period_field.select.get_selected_id():
		Constants.JournalExportPeriod.LAST_SESSION:
			note.text = "Все записи с начала последнего подключения VPN до отключения или ошибки. Если сеанс ещё идёт — до текущего момента."
		Constants.JournalExportPeriod.APP_START:
			note.text = "Все записи с момента запуска приложения, включая время, когда VPN был выключен."
		_:
			note.text = "Все записи за период, независимо от поиска и фильтров."


func _on_inline_choices_requested() -> void:
	var available_height: float = panel.spare_content_height() + note.get_combined_minimum_size().y
	note.hide()
	period_field.select.show_inline_choices(inline_choices, available_height)


func _on_export() -> void:
	close_dialog({"period": period_field.select.get_selected_id()})


func _on_close() -> void:
	close_dialog({})

# --- Public ---

func set_data(data: Dictionary) -> void:
	var to_clipboard: bool = data.get("clipboard", false)
	title.text = "Копирование логов" if to_clipboard else "Экспорт логов"
	copy.visible = to_clipboard
	download.visible = not to_clipboard
	var period: KitSelect = period_field.select
	period.popup_bottom_limit = copy if to_clipboard else download
	for id: Constants.JournalExportPeriod in Constants.JOURNAL_EXPORT_LABELS:
		if to_clipboard and id not in COPY_PERIODS:
			continue
		period.add_item(Constants.JOURNAL_EXPORT_LABELS[id], id)
	period.select(period.get_item_index(Constants.JournalExportPeriod.HOUR if to_clipboard else Constants.JournalExportPeriod.THREE_DAYS))

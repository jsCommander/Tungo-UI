class_name InstallJournal extends VBoxContainer

# --- State ---

var _ru: bool
var _file: FileAccess
var _started: bool = false
var _has_lines: bool = false

# --- @onready ---

@onready var _caption: Label = %JournalTitle
@onready var _entries: RichTextLabel = %Entries
@onready var _copy: Button = %Copy
@onready var _save: Button = %Save
@onready var _folder: FileDialog = %Folder

# --- Lifecycle ---

func _ready() -> void:
	_copy.pressed.connect(_copy_all)
	_save.pressed.connect(_choose_folder)
	_folder.dir_selected.connect(_save_copy)

# --- Handlers ---

func _copy_all() -> void:
	DisplayServer.clipboard_set(_entries.get_parsed_text())
	_copy.text = "Скопировано" if _ru else "Copied"

func _choose_folder() -> void:
	_folder.title = "Куда сохранить журнал?" if _ru else "Choose a folder for the log"
	_folder.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	_folder.popup_centered_clamped(Vector2i(700, 500))

func _save_copy(directory: String) -> void:
	var copy: FileAccess = _create_log(directory)
	if copy != null and _write(copy, _entries.get_parsed_text() + "\n"):
		_caption.text = ("Сохранено: " if _ru else "Saved: ") + copy.get_path().get_file()
		_caption.tooltip_text = copy.get_path()
	else:
		_caption.text = "Не удалось сохранить. Выберите другую папку." if _ru else "Save failed. Choose another folder."

# --- Public ---

func begin(ru: bool, test: bool) -> void:
	_ru = ru
	_copy.text = "Копировать" if ru else "Copy"
	_copy.tooltip_text = "Скопировать весь журнал в буфер обмена" if ru else "Copy the entire log to the clipboard"
	_save.text = "Сохранить журнал" if ru else "Save log"
	_save.tooltip_text = "Сохранить журнал в выбранную папку" if ru else "Save the log to a folder"
	var title: String = "Журнал установки" if ru else "Installation log"
	if not _started:
		_started = true
		var directory: String = OS.get_user_data_dir().path_join("logs")
		if OS.get_name() == "Linux":
			var state: String = OS.get_environment("XDG_STATE_HOME")
			if not state.is_absolute_path():
				state = OS.get_environment("HOME").path_join(".local/state")
			directory = state.path_join("TunGo/installer")
		if not test and DirAccess.make_dir_recursive_absolute(directory) == OK:
			_file = _create_log(directory)
	if _file != null:
		_caption.tooltip_text = _file.get_path()
	elif not test:
		title += " · Автосохранение недоступно" if ru else " · Autosave unavailable"
	_caption.text = title
	show()
	record("TunGo %s · %s · %s" % [ProjectSettings.get_setting("application/config/version"), OS.get_name(), Time.get_date_string_from_system()])
	record("Checking installer files.")

func record(message: String) -> void:
	var line: String = "%s  %s" % [Time.get_time_string_from_system(), message]
	if _has_lines:
		_entries.add_text("\n")
	_entries.add_text(line)
	_has_lines = true
	_copy.text = "Копировать" if _ru else "Copy"
	if _file != null and not _write(_file, line + "\n"):
		_file = null
		_caption.text = "Ошибка записи. Сохраните копию журнала." if _ru else "Write failed. Save a copy of the log."

# --- Private ---

func _create_log(directory: String) -> FileAccess:
	var path: String = directory.path_join("TunGo-install.%s.log" % Crypto.new().generate_random_bytes(6).hex_encode())
	var folder: DirAccess = DirAccess.open(directory)
	if folder == null or FileAccess.file_exists(path) or folder.is_link(path.get_file()):
		return null
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file != null and OS.get_name() != "Windows" and FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER) != OK:
		file.close()
		DirAccess.remove_absolute(path)
		return null
	return file

func _write(file: FileAccess, text: String) -> bool:
	if not file.store_string(text):
		return false
	file.flush()
	return file.get_error() == OK

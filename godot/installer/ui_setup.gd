extends CenterContainer

# --- Enums ---

enum Action { INSTALL, CHECK_CLOSED, OPEN, CHECK_SERVICE, DOWNLOAD, CLOSE }

# --- Constants ---

const PAYLOAD := "res://payload.bin"
const BackendConnection = preload("res://components/vpn/backend_connection.gd")
const RELEASES: String = "https://github.com/jsCommander/Tungo-UI/releases/latest"
const RESULTS := {
	0: "Installation verified successfully.",
	1: "Installation failed.",
	2: "Installer file verification failed.",
	3: "Required application files are missing.",
	4: "Linux requires systemd as the system manager.",
	5: "Administrator approval unavailable: pkexec is missing or not executable.",
	6: "Quit TunGo before retrying installation.",
	7: "Update failed. Previous version restored.",
	8: "Application files installed. VPN service unavailable to the installing user.",
	9: "Installed macOS application signature verification failed.",
	10: "Could not write or verify the local package copy.",
	11: "Unsupported Linux distribution.",
	12: "Installation rolled back. New application files removed.",
	13: "Could not start the installation worker.",
	14: "A system path is not owned by root.",
	15: "A system path allows group or other users to write.",
	16: "Setup cannot modify a systemd unit it does not manage.",
	17: "Unexpected file type in the installation path.",
	18: "Could not verify the installation path.",
	126: "Administrator approval cancelled.",
	127: "Administrator approval was not granted.",
}
const OPERATIONS: Dictionary = {
	"system": ["Проверяем систему", "Checking system"],
	"backup": ["Создаём резервную копию", "Backing up TunGo"],
	"files": ["Копируем файлы", "Copying files"],
	"service": ["Настраиваем VPN", "Setting up VPN"],
	"verify": ["Проверяем установку", "Verifying installation"],
	"rollback": ["Восстанавливаем файлы", "Restoring files"],
	"remove": ["Удаляем TunGo", "Removing TunGo"],
}

# --- State ---

var _worker := Thread.new()
var _issue_paths: Dictionary[int, PackedStringArray] = {}
var _remove: bool = "--uninstall" in OS.get_cmdline_user_args()
var _next: Action = Action.INSTALL
var _ru := OS.get_locale_language() == "ru"
var _test := "--test-profile" in OS.get_cmdline_user_args()

# --- @onready ---

@onready var _content: VBoxContainer = %Content
@onready var _heading: Label = %Heading
@onready var _message: Label = %Message
@onready var _action: Button = %Action
@onready var _frog: FrogMascot = %Frog
@onready var _journal: InstallJournal = %Journal
@onready var _progress: KitProgressBar = %Progress
@onready var _version: String = ProjectSettings.get_setting("application/config/version")

# --- Lifecycle ---

func _ready() -> void:
	get_tree().auto_accept_quit = false
	_action.pressed.connect(_pressed)
	if _test and "--check-package" in OS.get_cmdline_user_args():
		_remove = false
		_start_worker(false)
		return
	_check_start()
	_action.grab_focus()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not _worker.is_started():
		get_tree().quit()

# --- Private ---

func _check_start() -> void:
	var blocker: int = _prerequisite_error()
	if blocker != 0:
		_show_result(blocker, false)
	else:
		_show_start(FileAccess.file_exists(_app_path()))

func _text(ru: String, en: String) -> String:
	return ru if _ru else en

func _prerequisite_error() -> int:
	if OS.get_name() == "Linux":
		var error: int = _linux_requirements()
		if error != 0:
			return error
	return 6 if _tungo_running() else 0

func _linux_requirements() -> int:
	var init: FileAccess = FileAccess.open("/proc/1/comm", FileAccess.READ)
	if init == null or init.get_line() != "systemd" or not DirAccess.dir_exists_absolute("/run/systemd/system"):
		return 4
	var release: FileAccess = FileAccess.open("/etc/os-release", FileAccess.READ)
	var distro: String = ""
	while release != null and not release.eof_reached():
		var line: String = release.get_line()
		if line.begins_with("ID="):
			distro = line.trim_prefix("ID=").strip_edges().replace('"', "").replace("'", "")
			break
	if distro not in ["ubuntu", "debian", "linuxmint", "pop", "fedora", "arch", "manjaro"]:
		return 11
	if not FileAccess.file_exists("/usr/bin/pkexec") or not (FileAccess.get_unix_permissions("/usr/bin/pkexec") & FileAccess.UNIX_EXECUTE_OTHER):
		return 5
	return 0

func _tungo_running(linux_ui_only: bool = false) -> bool:
	var output: Array = []
	match OS.get_name():
		"Linux":
			for pid: String in DirAccess.get_directories_at("/proc"):
				if not pid.is_valid_int() or pid.to_int() == OS.get_process_id():
					continue
				var path: String = "/proc/%s/" % pid
				var comm: FileAccess = FileAccess.open(path + "comm", FileAccess.READ)
				if comm == null:
					continue
				var process_name: String = comm.get_line()
				if linux_ui_only and process_name not in ["TunGo", "TunGo.tmpUpdate"]:
					continue
				if process_name not in ["TunGo", "TunGo.tmpUpdate", "tungo-backend", "tungo-tunnel", "tungo-worker"] \
						and not process_name.match("tungo-backend.t*") and not process_name.match("tungo-tunnel.t*") \
						and not process_name.match("tungo-worker.t*"):
					continue
				var stat: FileAccess = FileAccess.open(path + "stat", FileAccess.READ)
				if stat != null and not stat.get_line().contains(") Z "):
					return true
		"macOS":
			if OS.execute("/usr/bin/pgrep", ["-x", "TunGo|tungo-backend|tungo-tunnel"], output) == 0 and not output.is_empty():
				for pid: String in str(output[0]).split("\n", false):
					if pid.to_int() != OS.get_process_id():
						return true
		"Windows":
			# The installed tunnel service runs even when the desktop app is closed.
			var tasklist: String = OS.get_environment("SystemRoot").path_join("System32/tasklist.exe")
			if OS.execute(tasklist, ["/NH", "/FO", "CSV", "/FI", "IMAGENAME eq TunGo*"], output) == 0 and not output.is_empty():
				for row: String in str(output[0]).to_lower().split("\n", false):
					if row.get_slice(",", 0) in ['"tungo.exe"', '"tungo-backend.exe"'] and row.get_slice(",", 1).replace('"', "").to_int() != OS.get_process_id():
						return true
	return false

func _check_vpn() -> void:
	_next = Action.CHECK_CLOSED
	_action.text = _text("Проверить снова", "Check again")
	var runtime: String = "user://test-runtime" if _test else BackendConnection.runtime_dir()
	var connection: Dictionary = BackendConnection.read_runtime(runtime)
	if connection.is_empty():
		_show_vpn_state("")
		return
	var request := HTTPRequest.new()
	request.max_redirects = 0
	request.timeout = 2.0
	request.body_size_limit = 4194304
	add_child(request)
	_action.disabled = true
	_heading.text = _text("Проверяем VPN", "Checking VPN status")
	_message.text = _text("Запрашиваем состояние подключения в TunGo.", "Getting the connection status from TunGo.")
	var state: String = ""
	if request.request(connection.endpoint + "/state", ["Authorization: Bearer " + connection.token]) == OK:
		var response: Array = await request.request_completed
		if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200:
			var data: Variant = JSON.parse_string(response[3].get_string_from_utf8())
			if data is Dictionary and data.get("view") is Dictionary and data.view.get("snapshot") is Dictionary and data.view.snapshot.get("state") is String:
				state = data.view.snapshot.state
	request.queue_free()
	_action.disabled = false
	_show_vpn_state(state)
	_action.grab_focus()

func _show_vpn_state(state: String) -> void:
	match state:
		"connected", "connecting", "reconnecting", "restarting", "waiting_for_network", "waiting_for_device_wake_up":
			_heading.text = _text("Сначала отключите VPN", "Disconnect the VPN first")
			_message.text = _text("Откройте TunGo и нажмите «Отключить».", "Open TunGo and disconnect the VPN.")
		"disconnecting":
			_heading.text = _text("VPN отключается", "VPN is disconnecting")
			_message.text = _text("Дождитесь отключения и повторите проверку.", "Wait for the VPN to disconnect, then check again.")
		_:
			if OS.get_name() == "Linux" and not _tungo_running(true):
				_heading.text = _text("TunGo работает в фоне", "TunGo is still running")
				_message.text = _text("Откройте TunGo снова. Если VPN включён, отключите его. Затем выберите «Выход» в меню TunGo в системном трее.", "Reopen TunGo. If the VPN is on, disconnect it. Then choose Quit from the TunGo system tray menu.")
				if state in ["error", "disconnected"]:
					_message.text = _text("Откройте TunGo снова и выберите «Выход» в меню TunGo в системном трее.", "Reopen TunGo and choose Quit from its system tray menu.")
				return
			_heading.text = _text("Закройте TunGo", "Quit TunGo")
			_message.text = _text("В системном трее откройте меню TunGo и выберите «Выход».", "Open the TunGo menu in the system tray and choose Quit.")
			if OS.get_name() == "macOS":
				_message.text = _text("В окне TunGo нажмите ⌘Q.", "Press Command-Q in TunGo.")
			if state != "disconnected":
				_message.text = _text("Если VPN включён, сначала отключите его. ", "If the VPN is on, disconnect it first. ") + _message.text

func _feedback(tone: StringName = &"") -> void:
	var failed := tone == &"log_error"
	_frog.present(Constants.ConnectionState.ERROR if failed else Constants.ConnectionState.CONNECTED)
	_action.theme_type_variation = &"KitButton" if failed or _next == Action.CLOSE else &"PowerButton"
	if tone == &"":
		_heading.remove_theme_color_override("font_color")
		return
	_heading.add_theme_color_override("font_color", get_theme_color(tone, "App"))

func _show_start(installed: bool) -> void:
	_next = Action.INSTALL
	_feedback()
	_message.show()
	_heading.text = _text("Установка TunGo %s", "TunGo %s Setup") % _version
	_message.text = _text("Для настройки VPN нужны права администратора.", "VPN setup requires administrator approval.")
	_action.text = _text("Установить", "Install")
	if _remove:
		_heading.text = _text("Удалить TunGo?", "Uninstall TunGo?")
		_message.text = _text("Приложение и служба VPN будут удалены. Ваши профили сохранятся.", "The app and VPN service will be removed. Your profiles will be kept.")
		_action.text = _text("Удалить TunGo", "Uninstall TunGo")
	elif installed:
		_heading.text = _text("Переустановка TunGo %s", "Reinstall TunGo %s") % _version
		_message.text = _text("Для переустановки нужны права администратора. Ваши профили сохранятся.", "Reinstallation requires administrator approval. Your profiles will be kept.")
		_action.text = _text("Переустановить", "Reinstall")

func _show_step(step: int) -> void:
	if step == 1:
		_open_journal()
	_feedback()
	_action.hide()
	_message.hide()
	_progress.show()
	_heading.text = _text("Установка TunGo %s", "TunGo %s Setup") % _version
	if _remove:
		_heading.text = _text("Удаление TunGo", "Uninstalling TunGo")
	var caption: String
	match step:
		1: caption = _text("Проверяем файлы установщика", "Checking setup files")
		2:
			_journal.record("Installer files verified.")
			_journal.record("Requesting administrator approval.")
			caption = _text("Запрашиваем права", "Requesting approval")
		3:
			_journal.record("Checking installed files and user access.")
			caption = _text("Проверяем установку", "Verifying installation")
	_progress.present([0.0, 2.0, 5.0, 95.0][step], caption)

func _open_journal() -> void:
	var window := get_window()
	if not _journal.visible and DisplayServer.get_name() != "headless":
		var area := DisplayServer.screen_get_usable_rect(window.current_screen)
		var height := clampi(area.size.y - 60, 480, 680)
		var top := window.position.y - roundi((height - window.size.y) * 0.5)
		window.size = Vector2i(500, height)
		window.position.y = clampi(top, area.position.y + 30, area.end.y - height - 10)
		_frog.custom_minimum_size = Vector2(160, clampi(height - 550, 68, 130))
	_content.custom_minimum_size.y = window.size.y - 68
	_journal.begin(_ru, _test)

func _app_path() -> String:
	match OS.get_name():
		"Windows": return OS.get_environment("ProgramW6432").path_join("TunGo/TunGo.exe")
		"macOS": return "/Applications/TunGo.app/Contents/MacOS/TunGo"
		_: return "/opt/TunGo/TunGo"

func _pressed() -> void:
	if _worker.is_started():
		return
	if _next == Action.CLOSE:
		get_tree().quit()
		return
	if _next == Action.CHECK_CLOSED:
		_check_start()
		return
	if _next == Action.DOWNLOAD:
		if not _test and OS.shell_open(RELEASES) != OK:
			_message.text = _text("Откройте в браузере: ", "Open in your browser: ") + RELEASES
			_journal.record("Could not open the releases page.")
		return
	if _next == Action.OPEN:
		if _test:
			get_tree().quit()
			return
		var pid := OS.create_process("/usr/bin/open", ["/Applications/TunGo.app"]) if OS.get_name() == "macOS" else OS.create_process(_app_path(), [])
		if pid > 0:
			get_tree().quit()
		else:
			_show_launch_error()
		return
	if _next == Action.INSTALL:
		var blocker: int = _prerequisite_error()
		if blocker != 0:
			_show_result(blocker, false)
			return
	_start_worker(_next == Action.CHECK_SERVICE)

func _start_worker(check_only: bool) -> void:
	_issue_paths.clear()
	_show_step(3 if check_only else 1)
	if _worker.start(_run_install.bind(check_only)) != OK:
		_finish(13)

func _run_install(check_only: bool) -> void:
	var result: int = _verify_installation() if check_only else _install()
	_finish.call_deferred(result)

func _install() -> int:
	var digest := str(ProjectSettings.get_setting("setup/sha256", ""))
	if digest.length() != 64 or FileAccess.get_sha256(PAYLOAD) != digest:
		return 2
	var suffix := ".exe" if OS.get_name() == "Windows" else ""
	var path := OS.get_user_data_dir().path_join("TunGo-" + Crypto.new().generate_random_bytes(16).hex_encode() + suffix)
	if DirAccess.copy_absolute(PAYLOAD, path) != OK or FileAccess.get_sha256(path) != digest:
		DirAccess.remove_absolute(path)
		return 10
	var private_mode: int = FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER | FileAccess.UNIX_EXECUTE_OWNER
	if OS.get_name() != "Windows" and FileAccess.set_unix_permissions(path, private_mode) != OK:
		DirAccess.remove_absolute(path)
		return 10
	if _test:
		var checked: bool = "--check-package" not in OS.get_cmdline_user_args() or _run_package(path, "--check-package") == 0
		DirAccess.remove_absolute(path)
		return 126 if checked else 2
	var blocker: int = _prerequisite_error()
	if blocker != 0:
		DirAccess.remove_absolute(path)
		return blocker
	_report_step.call_deferred(2)
	var result := _run_package(path, "--remove" if _remove else "--install")
	DirAccess.remove_absolute(path)
	if result != 0 or _remove:
		return result
	_report_step.call_deferred(3)
	return _verify_installation()

func _verify_installation() -> int:
	var app := _app_path()
	var helper := app.get_base_dir().path_join("tungo-tunnel")
	if OS.get_name() == "Linux":
		helper = "/usr/local/lib/tungo/tungo-tunnel"
	elif OS.get_name() == "Windows":
		helper += ".exe"
	if not FileAccess.file_exists(app) or not FileAccess.file_exists(app.get_base_dir().path_join("tungo-backend.exe" if OS.get_name() == "Windows" else "tungo-backend")):
		return 3
	if ProjectSettings.get_setting("setup/extension", false):
		return 0 if OS.execute("/usr/bin/codesign", ["--verify", "--deep", "--strict", "/Applications/TunGo.app"]) == 0 else 9
	if not FileAccess.file_exists(helper):
		return 3
	return 0 if OS.execute(helper, ["--check-service"]) == 0 else 8

func _report_step(step: int) -> void:
	if _worker.is_started():
		_show_step(step)

func _run_package(path: String, operation: String) -> int:
	var process: Dictionary = OS.execute_with_pipe(path, [operation])
	if process.is_empty():
		return 13
	var pipe: FileAccess = process.stdio
	var result: int = -1
	while pipe.get_error() == OK:
		var line: String = pipe.get_line()
		if line.is_empty():
			continue
		var entry: Variant = JSON.parse_string(line)
		if result >= 0 or not entry is Dictionary or not entry.get("step") is String:
			result = 1
			continue
		var step: String = entry.step
		if step == "result":
			if entry.get("code") is float and entry.code == floorf(entry.code) and RESULTS.has(int(entry.code)):
				result = int(entry.code)
			else:
				result = 1
		elif (step == "log" or OPERATIONS.has(step)) and entry.get("progress") is float and entry.get("message", "") is String:
			if step == "log" and entry.get("path") is String and entry.get("code") is float:
				_record_path.call_deferred(int(entry.code), String(entry.path).left(200), String(entry.get("owner", "")))
			_worker_event.call_deferred(step, clampi(int(entry.progress), 0, 94), String(entry.get("message", "")).left(300))
		else:
			result = 1
	while OS.is_process_running(process.pid):
		OS.delay_msec(10)
	var exit_code: int = OS.get_process_exit_code(process.pid)
	if result < 0 or result != exit_code:
		_journal.record.call_deferred("Installer process ended without a matching result (exit code %d)." % exit_code)
		return 1
	return result

func _record_path(code: int, path: String, owner: String) -> void:
	if code == 14 and not owner.is_empty():
		path += _text(" — владелец: ", " — owner: ") + owner
	var paths: PackedStringArray = _issue_paths.get(code, PackedStringArray())
	if not paths.has(path):
		paths.append(path)
		_issue_paths[code] = paths

func _worker_event(step: String, progress: int, message: String) -> void:
	if not message.is_empty():
		_journal.record(message)
	if OPERATIONS.has(step):
		var captions: Array = OPERATIONS[step]
		_progress.present(progress, _text(captions[0], captions[1]))

func _finish(result: int) -> void:
	if _worker.is_started():
		_worker.wait_to_finish()
	if _test and "--check-package" in OS.get_cmdline_user_args():
		get_tree().quit(0 if result == 126 else result)
	_show_result(result, ProjectSettings.get_setting("setup/extension", false))

func _show_launch_error() -> void:
	_journal.record("Could not launch TunGo.")
	_feedback(&"log_error")
	_heading.text = _text("TunGo не открылся", "TunGo didn’t open")
	_message.text = _text("Установка завершена. Попробуйте открыть TunGo ещё раз или запустите его из меню приложений.", "Installation is complete. Try again or open TunGo from your applications menu.")
	_action.text = _text("Открыть ещё раз", "Try opening again")

func _show_result(result: int, extension: bool) -> void:
	if _journal.visible:
		if _remove:
			_journal.record("Uninstall returned code %d." % result)
		else:
			_journal.record(RESULTS.get(result, "Installation failed."))
	_progress.hide()
	_message.show()
	_action.show()
	_next = Action.CLOSE
	_action.text = _text("Закрыть", "Close")
	if _remove and result == 0:
		_feedback(&"log_core")
		_heading.text = _text("TunGo удалён", "TunGo uninstalled")
		_message.text = _text("Ваши профили сохранены.", "Your profiles have been kept.")
	elif _remove and result not in [2, 4, 5, 6, 11, 13, 14, 15, 16, 17, 18, 127]:
		_next = Action.INSTALL
		_feedback(&"log_warn" if result == 126 else &"log_error")
		_heading.text = _text("Удаление отменено", "Uninstall cancelled") if result == 126 else _text("Удаление не завершено", "Uninstall incomplete")
		_message.text = _text("Повторите удаление и подтвердите запрос прав администратора.", "Retry and approve the administrator prompt.")
		_action.text = _text("Повторить", "Retry")
	elif result == 0:
		_next = Action.OPEN
		_feedback(&"log_core")
		_frog.pet()
		_heading.text = _text("TunGo %s установлен", "TunGo %s installed") % _version
		_message.text = _text("Всё готово для подключения к VPN.", "You’re ready to connect to the VPN.")
		if extension:
			_message.text = _text("При первом подключении разрешите VPN в macOS.", "Allow VPN access when macOS asks.")
		_action.text = _text("Открыть TunGo", "Open TunGo")
	elif result == 126:
		_next = Action.INSTALL
		_feedback(&"log_warn")
		_heading.text = _text("Установка отменена", "Installation cancelled")
		_message.text = _text("Файлы TunGo не изменились. Чтобы продолжить, подтвердите запрос прав администратора.", "TunGo files are unchanged. Approve the administrator prompt to continue.")
		_action.text = _text("Запросить права снова", "Request approval again")
	else:
		match result:
			2, 9:
				_next = Action.DOWNLOAD
				_action.text = _text("Открыть страницу загрузки", "Open download page")
				if result == 2:
					_heading.text = _text("Установщик повреждён", "Damaged installer")
					_message.text = _text("Установка не началась. Скачайте новый установщик TunGo с GitHub.", "Installation hasn’t started. Download a fresh TunGo installer from GitHub.")
				else:
					_heading.text = _text("Подпись не прошла проверку", "Signature check failed")
					_message.text = _text("Не открывайте TunGo. Скачайте новый установщик с GitHub.", "Don’t open TunGo. Download a new installer from GitHub.")
			3:
				_next = Action.INSTALL
				_heading.text = _text("Установка не завершена", "Installation incomplete")
				_message.text = _text("Часть файлов TunGo отсутствует. Переустановка восстановит их и сохранит ваши профили.", "Required TunGo files are missing. Reinstall TunGo to restore them and keep your profiles.")
				_action.text = _text("Переустановить TunGo", "Reinstall TunGo")
			4:
				_heading.text = _text("Нужен Linux с systemd", "Linux with systemd required")
				_message.text = _text("Без systemd TunGo не сможет запустить VPN. Установка недоступна. Подойдёт, например, Ubuntu или Fedora с systemd.", "TunGo needs systemd to start its VPN service. Setup can’t run here. Use Linux with systemd, such as Ubuntu or Fedora.")
			5:
				_heading.text = _text("Нельзя запросить права", "Approval unavailable")
				_message.text = _text("Linux не может запросить пароль. Попросите администратора настроить pkexec для запроса прав. Затем откройте мастер снова.", "Linux can’t request administrator approval. Ask your administrator to enable permission prompts (pkexec), then reopen setup.")
			6:
				_check_vpn()
			7:
				_heading.text = _text("Обновление не удалось", "Update rolled back")
				_message.text = _text("Прежняя версия TunGo восстановлена. Откройте её из меню приложений.", "The update failed. Your previous version was restored. Open it from the applications menu.")
			8:
				_next = Action.CHECK_SERVICE
				_heading.text = _text("Служба VPN недоступна", "VPN service unavailable")
				_message.text = _text("TunGo установлен, но VPN пока недоступен. Повторите проверку. Если ошибка останется, сохраните журнал для поддержки.", "TunGo is installed, but VPN is unavailable. Check the service again. If it’s still unavailable, save the log for support.")
				_action.text = _text("Проверить службу", "Check VPN service")
			10:
				_next = Action.INSTALL
				_heading.text = _text("Файлы не скопированы", "Couldn’t copy setup files")
				_message.text = _text("Установка не началась. Проверьте свободное место на диске и доступ к домашней папке.", "Installation hasn’t started. Check free disk space and write access to your home folder.")
				_action.text = _text("Повторить копирование", "Try copying again")
			11:
				_heading.text = _text("Система не поддерживается", "Unsupported distribution")
				_message.text = _text("Для установки нужен один из дистрибутивов с systemd: Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch Linux или Manjaro.", "Setup requires Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch Linux or Manjaro with systemd. Installation hasn’t started.")
			12:
				_heading.text = _text("TunGo не установлен", "TunGo was not installed")
				_message.text = _text("Мастер удалил файлы незавершённой установки. Сохраните журнал и отправьте его в поддержку TunGo.", "Setup removed the incomplete installation. Save the log and send it to TunGo support.")
			13:
				_heading.text = _text("Мастер не может продолжить", "Setup can’t continue")
				_message.text = _text("Закройте установщик и откройте его снова.", "Close setup and open it again.")
			14, 15:
				_heading.text = _text("Неверные права доступа", "Incorrect permissions")
				var paths: PackedStringArray = PackedStringArray()
				paths.append_array(_issue_paths.get(14, PackedStringArray()))
				paths.append_array(_issue_paths.get(15, PackedStringArray()))
				_message.text = "\n".join(paths)
				if _issue_paths.has(14):
					_message.text += _text("\nОжидаемый владелец: root", "\nExpected owner: root")
				if _issue_paths.has(15):
					_message.text += _text("\nПраво записи — только у владельца.", "\nOnly the owner may write.")
			16:
				_heading.text = _text("Конфликт настроек systemd", "Conflicting systemd unit")
				_message.text = _text("Файл не помечен как созданный TunGo. Мастер оставил его без изменений. Попросите администратора проверить файл:", "This unit has no TunGo Setup marker. Setup left it unchanged. Ask your administrator to review it:")
			17:
				_heading.text = _text("Неожиданный тип файла", "Unexpected file type")
				_message.text = _text("Проверьте тип файла или каталога. Символические ссылки здесь недопустимы:", "Check the file or directory type. Symbolic links are not allowed here:")
			18:
				_heading.text = _text("Не удалось проверить путь", "Path check failed")
				_message.text = _text("Проверьте доступ и содержимое по указанному пути. Подробности в журнале:", "Check access and contents at this path. See the log for details:")
			127:
				_heading.text = _text("Нет прав администратора", "Approval not granted")
				_message.text = _text("Linux не разрешил установку. Попросите администратора установить TunGo для вашей учётной записи.", "Linux denied installation. Ask your administrator to install TunGo for your account.")
			_:
				_heading.text = _text("Установка не завершена", "Installation incomplete")
				_message.text = _text("TunGo не готов к работе. Сохраните журнал и отправьте его в поддержку TunGo.", "TunGo isn’t ready. Save the log and send it to TunGo support.")
		if result not in [14, 15] and _issue_paths.has(result):
			_message.text += "\n" + "\n".join(_issue_paths[result])
		_feedback(&"log_warn" if result in [4, 5, 6, 11, 127] else &"log_error")
	_action.grab_focus()

extends Node

# --- Constants ---

const PROFILE: Script = preload("res://tests/fixtures/native_profile.gd")

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- State ---

var _directory: String = ""
var _started: bool = false
var _received: bool = false
var _stopped: bool = false
var _operations: int = 0
var _message: String = ""

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		tests.after_each = _cleanup
		_run.call_deferred()

# --- Handlers ---

func _on_view(_view: VpnView) -> void:
	_received = true


func _on_operation(message: String) -> void:
	_operations += 1
	_message = message


func _on_stopped() -> void:
	_stopped = true

# --- Private ---

func _run() -> void:
	await tests.describe("Profile lifecycle", func() -> void:
		await tests.it("imports through the form, reports a rejected connection and deletes only after confirmation", func() -> void:
			_directory = ProjectSettings.globalize_path("res://temp/ui-review/profile-journey-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			await story.open(Vector2i(1280, 800), 0)
			SB.vpn_changed.connect(_on_view)
			SB.operation_finished.connect(_on_operation)
			VPN.stopped.connect(_on_stopped)
			var remembered: VpnView = VpnView.new()
			remembered.received = true
			remembered.synchronized = true
			remembered.snapshot.state = Constants.ConnectionState.CONNECTED
			var old_profile: ProfileInfo = ProfileInfo.new()
			old_profile.id = "previous-fixture-profile"
			old_profile.name = "Сохранённый профиль"
			old_profile.endpoint = "example.invalid:443"
			remembered.profiles.append(old_profile)
			var cache: VpnViewCache = VpnViewCache.new(_directory.path_join("ui-view.cfg"))
			if not tests.check(cache.write(remembered) == OK, "This fixture has a previous UI view before reopening"):
				return
			_started = true
			VPN.start_backend(story.backend_executable(), _directory)
			tests.check(story.shell.picker.get_item_text(0) == "Сохранённый профиль" and story.shell.status_label.text == "Подключено" and story.shell.power.disabled and not story.shell.alert.visible, "Startup quietly restores the previous profile and status while waiting for native Hello")
			if not await story.until(func() -> bool: return _received and VPN.view.synchronized and story.shell.power.text == "Добавить профиль", "The real service replaces stale cached metadata with its actual empty store"):
				return
			await story.click(story.shell.power)
			var dialog: BaseDialog = story.app.dialog_manager.current_dialog
			await story.type_text(dialog.get_node("%ProfileName") as LineEdit, "Тестовый профиль")
			await story.click(dialog.get_node("%Manual") as Button)
			var content: TextEdit = dialog.get_node("%Content") as TextEdit
			await story.type_text(content, "invalid-profile-do-not-echo")
			var previous: int = _operations
			await story.click(dialog.get_node("%Import") as Button)
			await story.until(func() -> bool: return _operations > previous, "Invalid import returns a result")
			var error: Label = dialog.get_node("%Error") as Label
			tests.check(story.fits(content) and story.fits(error) and not error.text.is_empty() and not error.text.contains("do-not-echo"), "Invalid input stays editable and reports an error without exposing its contents")
			await story.type_text(content, PROFILE.content(), true)
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return not story.app.dialog_manager.is_open and story.shell.power.text == "Подключить", "A valid profile is confirmed by the backend and closes import"):
				return
			tests.check(story.shell.picker.get_item_text(0) == "Тестовый профиль" and story.shell.power.text == "Подключить", "Home shows the imported profile and offers connection")
			await story.cleanup()
			await story.open(Vector2i(1280, 800), 0, true)
			tests.check(story.shell.picker.get_item_text(0) == "Тестовый профиль" and story.shell.status_label.text == "Не подключено" and story.connections == 0, "Reopening the UI reuses the service's known profiles and state without Connect")
			previous = _operations
			await story.click(story.shell.power)
			await story.until(func() -> bool: return _operations > previous, "Connect receives the native test-profile refusal")
			tests.check(not _message.is_empty() and story.shell.alert.message_label.text == _message and story.shell.status_label.text == "Не подключено" and not story.shell.power.button_pressed, "A rejected request shows its reason without falsely claiming VPN is connected")
			await story.click(story.shell.nav_logs)
			await story.until(func() -> bool: return story.shell.log_text.get_parsed_text().contains("SERVICE/PROFILES") and story.shell.log_text.get_parsed_text().contains("Тестовый профиль"), "The journal identifies the service and the profile behind its entries")
			await story.scroll_to_top(story.shell.page_scroll)
			await story.capture("service-journal")
			var export_path: String = _directory.path_join("exported-journal.log")
			story.shell.export_dialog.use_native_dialog = false
			story.shell.export_dialog.current_dir = _directory
			story.shell.export_dialog.current_file = "exported-journal.log"
			await story.click(story.shell.log_export)
			if not await story.until(func() -> bool: return story.shell.export_dialog.visible, "The journal export is loaded from the backend"):
				return
			await story.key(KEY_ENTER, story.shell.export_dialog)
			tests.check(FileAccess.get_file_as_string(export_path).contains("[DEBUG] [SERVICE/HTTP"), "Export includes persisted HTTP diagnostics")
			await story.scroll_to_top(story.shell.page_scroll)
			previous = _operations
			await story.click(story.shell.log_clear)
			await story.until(func() -> bool: return _operations > previous and story.shell.log_text.text.is_empty(), "Clear journal is confirmed by the native backend")
			tests.check(story.shell.log_text.text.is_empty() and not story.shell.alert.visible, "The journal reader reflects clearing without a backend rejection")
			await story.click(story.shell.nav_profiles)
			var row: ProfileRow = story.shell.profile_rows.get_child(0) as ProfileRow
			if not await story.menu_item(row.actions, 1):
				return
			tests.check(story.fits(story.app.dialog_manager.current_dialog.get_node("%Confirm") as Button), "Requesting deletion first shows a confirmation action")
			await story.click(story.app.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(story.fits(row.select_button) and not story.app.dialog_manager.is_open, "Cancel preserves the profile on screen")
			if not await story.menu_item(row.actions, 1):
				return
			await story.click(story.app.dialog_manager.current_dialog.get_node("%Confirm") as Button)
			await story.until(func() -> bool: return story.shell.profiles_empty.is_visible_in_tree(), "Confirmed deletion restores the empty profile list")
			await story.click(story.shell.nav_home)
			tests.check(story.shell.power.text == "Добавить профиль" and not story.shell.picker.is_visible_in_tree(), "Deleting the last profile restores the empty Home page")
		)
	)
	await tests.finish()


func _cleanup() -> void:
	if _started and not _stopped:
		VPN.shutdown()
		await story.until(func() -> bool: return _stopped, "The fixture's backend acknowledges shutdown")
	await story.cleanup()
	if not _directory.is_empty():
		await story.until(func() -> bool: return not FileAccess.file_exists(_directory.path_join("runtime/tungo-instance-lock.json")), "The fixture's runtime endpoint is released")
		for path: String in ["exported-journal.log", "data/tungo.db", "data/tungo.db-journal", "runtime/control.lock", "ui-view.cfg", "ui-view.cfg.tmp", "data", "runtime", ""]:
			var target: String = _directory.path_join(path)
			if FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target):
				var result: Error = DirAccess.remove_absolute(target)
				if result != OK:
					tests.check(false, "Cannot clean this fixture's path: " + path)

extends Node

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- State ---

var _directory: String = ""
var _launcher: String = ""
var _started: bool = false
var _stopped: bool = false
var _allow_warning: bool = false
var _unexpected_warning: bool = false

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		tests.after_each = _cleanup
		_run.call_deferred()

# --- Handlers ---

func _on_view(view: VpnView) -> void:
	if not _allow_warning and not view.sync_message.is_empty():
		_unexpected_warning = true

# --- Private ---

func _run() -> void:
	await tests.describe("Native backend recovery", func() -> void:
		await tests.it("retains the known state during a probe and warns only when the isolated service really cannot recover", func() -> void:
			_directory = ProjectSettings.globalize_path("res://temp/ui-review/backend-recovery-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			_launcher = _directory.path_join("tungo-backend")
			tests.check(DirAccess.make_dir_recursive_absolute(_directory.path_join("runtime")) == OK, "The service fixture uses a new isolated runtime")
			if not tests.check(DirAccess.copy_absolute(story.backend_executable(), _launcher + ".bin", 448) == OK, "Only a disposable copy of the backend is used"):
				return
			var script: FileAccess = FileAccess.open(_launcher, FileAccess.WRITE)
			if not tests.check(script != null, "The fixture launcher is writable"):
				return
			# Record only this fixture's PID; never stop a user's backend. Missing
			# .bin simulates a genuinely unavailable service without stderr noise.
			script.store_string("#!/bin/sh\n[ -x \"$0.bin\" ] || exit 1\nprintf '%s' \"$$\" > \"$0.pid\"\nexec \"$0.bin\" \"$@\"\n")
			script.close()
			tests.check(OS.execute("/bin/chmod", ["700", _launcher]) == 0, "The isolated launcher is executable")
			var pid: int = OS.create_process(_launcher, ["--test-profile", "--runtime", _directory.path_join("runtime"), "--data", _directory.path_join("data")])
			if not tests.check(pid > 0, "The test-only backend starts without a real VPN"):
				return
			if not await story.until(func() -> bool: return FileAccess.file_exists(_directory.path_join("runtime/tungo-instance-lock.json")), "The fixture publishes its native endpoint"):
				return
			await story.open(Vector2i(390, 844), 0, true)
			SB.vpn_state_changed.connect(_on_view)
			SB.vpn_stopped.connect(func() -> void: _stopped = true)
			_started = true
			VpnControl.start_backend(_launcher, _directory)
			if not await story.until(func() -> bool: return VpnControl.view.synchronized, "The local HTTP API supplies the actual service state"):
				return
			var known_status: String = story.shell.home.connection_status.text
			tests.check(not _unexpected_warning and not story.shell.notice_overlay.alert.visible, "Ordinary startup does not flash a service warning")
			tests.check(DirAccess.rename_absolute(_launcher + ".bin", _launcher + ".offline") == OK, "Only this fixture's backend is temporarily made unavailable")
			tests.check(OS.kill(pid) == OK, "The failure affects only the process this test started")
			if not await story.until(func() -> bool: return not VpnControl.view.synchronized, "The client detects the closed local connection"):
				return
			await get_tree().create_timer(0.25).timeout
			var home: HomePage = story.shell.home
			tests.check(not _unexpected_warning and not story.shell.notice_overlay.alert.visible and home.hero_status.text == "Проверяем статус VPN…" and home.status_spinner.is_visible_in_tree(), "A fresh service check shows progress without a failure warning")
			_allow_warning = true
			if not await story.until(func() -> bool: return story.shell.notice_overlay.alert.visible, "The unavailable service eventually produces a real failure warning", 7.0):
				return
			tests.check(story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Предупреждение:") and not VpnControl.view.sync_message.is_empty(), "An actual failed native probe reports its cause")
			await story.capture("native-service-unavailable")
			tests.check(DirAccess.rename_absolute(_launcher + ".offline", _launcher + ".bin") == OK, "The fixture service becomes available again")
			if not await story.until(func() -> bool: return VpnControl.view.synchronized, "A real replacement backend confirms its state", 7.0):
				return
			tests.check(not story.shell.notice_overlay.alert.visible and story.shell.home.connection_status.text == known_status and not story.shell.home.power.disabled, "Recovery clears the warning and restores normal controls")
			tests.check(story.connections == 0 and story.disconnections == 0, "Service recovery never replays Connect or Disconnect")
			await story.capture("native-service-recovered")
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_logs)
			await story.click(story.shell.journal_screen.log_filters_button)
			var filters_dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var filters: JournalFilterGroup = filters_dialog.get_node("%Filters") as JournalFilterGroup
			await story.choose(filters.period_field.select, filters.period_field.select.get_item_index(Constants.JournalExportPeriod.ALL))
			await story.menu_item(filters.level, 0)
			await story.key(KEY_ESCAPE, filters.level.get_popup())
			await story.click(filters_dialog.get_node("%Apply") as Button)
			await story.until(func() -> bool:
				var text: String = story.shell.journal_screen.log_text.get_parsed_text()
				return text.contains("[HTTP · run") and text.contains("Request completed: GET /state · HTTP 200") and text.contains("[UI/HTTP · run") and text.contains("[UI/WEBSOCKET · run") and text.contains("WebSocket /events unavailable") and text.contains("VPN event subscription opened")
			, "The journal contains HTTP request results and WebSocket recovery diagnostics")
			var logs: RichTextLabel = story.shell.journal_screen.log_text
			await story.until(func() -> bool: return logs.get_parsed_text().count("TunGo backend started") == 2, "All periods include both service runs")
			await story.click(story.shell.journal_screen.log_filters_button)
			filters_dialog = story.shell.dialog_manager.current_dialog
			filters = filters_dialog.get_node("%Filters") as JournalFilterGroup
			await story.choose(filters.period_field.select, filters.period_field.select.get_item_index(Constants.JournalExportPeriod.APP_START))
			await story.click(filters_dialog.get_node("%Apply") as Button)
			await story.until(func() -> bool: return logs.get_parsed_text().count("TunGo backend started") == 2, "Application launch includes both service runs")
		)
	)
	await tests.finish()


func _cleanup() -> void:
	if not _launcher.is_empty() and FileAccess.file_exists(_launcher + ".offline"):
		DirAccess.rename_absolute(_launcher + ".offline", _launcher + ".bin")
	if _started and not _stopped:
		if not VpnControl.view.synchronized:
			await story.until(func() -> bool: return VpnControl.view.synchronized, "The restored fixture can be shut down safely", 8.0)
		if VpnControl.view.synchronized:
			SB.vpn_shutdown_requested.emit()
			await story.until(func() -> bool: return _stopped, "The fixture backend acknowledges shutdown")
		else:
			_stop_fixture_process()
			SB.vpn_detach_requested.emit()
	elif not _started:
		_stop_fixture_process()
	if SB.vpn_state_changed.is_connected(_on_view):
		SB.vpn_state_changed.disconnect(_on_view)
	await story.cleanup()
	if not _directory.is_empty():
		for relative: String in ["runtime/tungo-instance-lock.json", "runtime/control.lock", "data/tungo.db", "data/tungo.db-journal", "tungo-backend.pid", "tungo-backend.bin", "tungo-backend.offline", "tungo-backend", "data", "runtime", ""]:
			var path: String = _directory.path_join(relative)
			if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
				tests.check(DirAccess.remove_absolute(path) == OK, "Clean only this backend fixture's path")


func _stop_fixture_process() -> void:
	var file: FileAccess = FileAccess.open(_launcher + ".pid", FileAccess.READ)
	if file != null:
		var pid: int = file.get_as_text().to_int()
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)

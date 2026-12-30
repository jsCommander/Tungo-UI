extends Node

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		_run.call_deferred()

# --- Private ---

func _run() -> void:
	await tests.describe("TunGo", func() -> void:
		await tests.it("User sees a warning during a service outage and can use the app after automatic recovery", func() -> void:
			if story.directory.is_empty():
				return
			var launcher: String = story.directory.path_join("tungo-backend")
			tests.check(DirAccess.make_dir_recursive_absolute(story.directory.path_join("runtime")) == OK, "The service fixture uses a new isolated runtime")
			if not tests.check(DirAccess.copy_absolute(story.backend_executable(), launcher + ".bin", 448) == OK, "Only a disposable copy of the backend is used"):
				return
			var script: FileAccess = FileAccess.open(launcher, FileAccess.WRITE)
			if not tests.check(script != null, "The fixture launcher is writable"):
				return
			# Record only this fixture's PID; never stop a user's backend. Missing
			# .bin simulates a genuinely unavailable service without stderr noise.
			script.store_string("#!/bin/sh\n[ -x \"$0.bin\" ] || exit 1\nprintf '%s' \"$$\" > \"$0.pid\"\nexec \"$0.bin\" \"$@\"\n")
			script.close()
			tests.check(OS.execute("/bin/chmod", ["700", launcher]) == 0, "The isolated launcher is executable")
			if not await story.open(Vector2i(390, 844), launcher):
				return
			var pid: int = FileAccess.get_file_as_string(launcher + ".pid").to_int()
			if not tests.check(pid > 0, "The test-only backend starts without a real VPN"):
				return
			var known_status: String = story.shell.home.connection_status.text
			tests.check(not story.shell.notice_overlay.alert.visible, "Ordinary startup does not flash a service warning")
			tests.check(DirAccess.rename_absolute(launcher + ".bin", launcher + ".offline") == OK, "Only this fixture's backend is temporarily made unavailable")
			# Let the platform host reap its own child when it detects the loss.
			tests.check(OS.execute("/bin/kill", ["-KILL", str(pid)]) == 0, "The failure affects only the process this test started")
			if not await story.until(func() -> bool: return story.shell.home.power.disabled, "The client detects the closed local connection"):
				return
			await get_tree().create_timer(0.25).timeout
			var home: HomePage = story.shell.home
			tests.check(not story.shell.notice_overlay.alert.visible and home.hero_status.text == "Проверяем статус VPN…" and home.status_spinner.is_visible_in_tree(), "A fresh service check shows progress without a failure warning")
			if not await story.until(func() -> bool: return story.shell.notice_overlay.alert.visible, "The unavailable service eventually produces a real failure warning", 7.0):
				return
			tests.check(story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Предупреждение:") and not story.shell.notice_overlay.alert.message_label.text.is_empty(), "An actual failed native probe reports its cause")
			await story.capture("native-service-unavailable")
			tests.check(DirAccess.rename_absolute(launcher + ".offline", launcher + ".bin") == OK, "The fixture service becomes available again")
			if not await story.until(func() -> bool: return not story.shell.home.power.disabled, "A real replacement backend confirms its state", 7.0):
				return
			tests.check(not story.shell.notice_overlay.alert.visible and story.shell.home.connection_status.text == known_status and not story.shell.home.power.disabled, "Recovery clears the warning and restores normal controls")
			await story.capture("native-service-recovered")
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_logs)
			var logs: RichTextLabel = story.shell.journal_screen.log_text
			await story.until(func() -> bool: return logs.get_parsed_text().count("TunGo backend started") == 2, "Logs since launch include both service runs")
		)
	)
	await tests.finish()

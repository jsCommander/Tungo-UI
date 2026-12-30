extends Node

# --- Constants ---

const PROFILE: Script = preload("res://tests/fixtures/native_profile.gd")

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- State ---

var _directory: String = ""
var _export_filename: String = ""
var _started: bool = false
var _received: bool = false
var _stopped: bool = false
var _operations: int = 0
var _message: String = ""
var _operation_code: int

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		tests.after_each = _cleanup
		_run.call_deferred()

# --- Handlers ---

func _on_view(_view: VpnView) -> void:
	_received = true


func _on_operation(message: String, code: int, _connection_command: bool) -> void:
	_operations += 1
	_message = message
	_operation_code = code


func _on_stopped() -> void:
	_stopped = true

# --- Private ---

func _run() -> void:
	await tests.describe("Profile lifecycle", func() -> void:
		await tests.it("imports and edits profiles, reports a rejected connection and deletes only after confirmation", func() -> void:
			_directory = ProjectSettings.globalize_path("res://temp/ui-review/profile-journey-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			await story.open(Vector2i(1280, 800), 0, true)
			SB.vpn_state_changed.connect(_on_view)
			SB.operation_finished.connect(_on_operation)
			SB.vpn_stopped.connect(_on_stopped)
			tests.check(story.shell.home.hero_status.text == "Инициализация…" and story.shell.home.power.disabled and story.shell.home.profile.disabled, "Startup disables connection and selection until the service responds")
			await story.click(story.shell.nav_logs)
			var logs: RichTextLabel = story.shell.journal_screen.log_text
			tests.check(logs.get_parsed_text().contains("[UI/APP] Interface opened: version=" + Constants.VERSION), "Logs show the interface version before the service starts")
			await story.click(story.shell.nav_home)
			_started = true
			VpnControl.start_backend(story.backend_executable(), _directory)
			if not await story.until(func() -> bool: return _received and VpnControl.view.synchronized and story.shell.home.power.text == "Добавить профиль", "The first response from the service displays its empty profile store"):
				return
			await story.click(story.shell.nav_logs)
			await story.until(func() -> bool: return logs.get_parsed_text().contains("TunGo backend started") and logs.get_parsed_text().contains("Interface opened"), "Logs also show backend startup")
			tests.check(logs.get_parsed_text().count("Interface opened") == 1, "The local startup event and its persisted copy appear only once")
			await story.click(story.shell.nav_profiles)
			await story.click(story.shell.profiles_import)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			await story.type_text(dialog.get_node("%ProfileName") as LineEdit, "Тестовый профиль")
			await story.click(dialog.get_node("%Manual") as Button)
			var content: TextEdit = dialog.get_node("%Content") as TextEdit
			await story.type_text(content, "invalid-profile-do-not-echo")
			var previous: int = _operations
			await story.click(dialog.get_node("%Import") as Button)
			await story.until(func() -> bool: return _operations > previous, "Invalid import returns a result")
			var error: RichTextLabel = dialog.get_node("%Error") as RichTextLabel
			tests.check(content.is_visible_in_tree() and error.is_visible_in_tree() and not error.text.is_empty() and not error.text.contains("do-not-echo"), "Invalid input stays editable and reports an error without exposing its contents")
			await story.type_text(content, PROFILE.content(), true)
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return not story.shell.dialog_manager.is_open and story.shell.home.power.text == "Подключить", "A valid profile is confirmed by the backend and closes import"):
				return
			tests.check(story.shell.home.profile.get_item_text(0) == "Тестовый профиль" and story.shell.home.power.text == "Подключить", "Home shows the imported profile and offers connection")
			await story.cleanup()
			await story.open(Vector2i(1280, 800), 0, true)
			tests.check(story.shell.home.profile.get_item_text(0) == "Тестовый профиль" and story.shell.home.connection_status.text == "Не подключено" and story.connections == 0, "Reopening the UI reuses the service's known profiles and state without Connect")
			var pending_button: Array[bool] = []
			var on_intent: Callable = func() -> void:
				if VpnControl.power_intent == Constants.PowerIntent.CONNECT:
					var home: HomePage = story.shell.home
					pending_button.append(home.power.text == "Отключить"
						and home.hero_status.text == "Подключение" and home.status_spinner.is_visible_in_tree()
						and VpnControl.view.snapshot.state == Constants.ConnectionState.DISCONNECTED)
			SB.vpn_power_intent_changed.connect(on_intent)
			previous = _operations
			await story.click(story.shell.home.power)
			await story.until(func() -> bool: return _operations > previous, "Connect receives the native test-profile refusal")
			SB.vpn_power_intent_changed.disconnect(on_intent)
			tests.check(pending_button == [true] and story.shell.home.power.text == "Подключить", "The button switches immediately before the service replies and returns to Connect when the attempt is refused")
			tests.check(not _message.is_empty() and story.shell.notice_overlay.alert.message_label.text == _message and story.shell.home.connection_status.text == "Не подключено" and not story.shell.home.power.button_pressed, "A rejected request shows its reason without falsely claiming VPN is connected")
			tests.check(_operation_code == 249 and story.shell.home.hero_status.text == "249_test_profile" and not story.shell.notice_overlay.alert.code_label.visible, "A rejected connection request shows its code and name above Connect and the toast only shows guidance")
			await story.click(story.shell.nav_logs)
			await story.until(func() -> bool: return story.shell.journal_screen.log_text.get_parsed_text().contains("SERVICE/PROFILES") and story.shell.journal_screen.log_text.get_parsed_text().contains("Тестовый профиль"), "The journal identifies the service and the profile behind its entries")
			if story.shell.notice_overlay.alert.visible:
				await story.click(story.shell.notice_overlay.alert.dismiss)
			story.resize(Vector2i(1280, 680))
			await story.frames()
			await story.scroll_to_top(story.shell.journal_screen.log_scroll)
			await story.capture("logs-desktop")
			story.resize(Vector2i(390, 844))
			await story.frames()
			await story.scroll_to_top(story.shell.journal_screen.log_scroll)
			await story.capture("logs-phone")
			story.resize(Vector2i(1280, 800))
			await story.frames()
			await story.scroll_to_top(story.shell.journal_screen.log_scroll)
			story.shell.journal_screen.export_dialog.use_native_dialog = false
			story.shell.journal_screen.export_dialog.current_dir = _directory
			await story.type_text(story.shell.journal_screen.log_search, "no matches in this view")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().is_empty() and not story.shell.journal_screen.log_export.disabled, "Export stays available when the view filters hide all records")
			await story.click(story.shell.journal_screen.log_export)
			dialog = story.shell.dialog_manager.current_dialog
			var period_field: KitSelectField = dialog.get_node("%Period") as KitSelectField
			var period: KitSelect = period_field.select
			var periods: Array[String] = []
			for index: int in period.item_count:
				periods.append(period.get_item_text(index))
			tests.check(periods == ["За последний час", "Последний сеанс VPN", "С запуска приложения", "За последние 6 часов", "За этот день", "За 3 дня", "За неделю", "Весь журнал"], "File export offers all eight periods")
			tests.check(period.text == "За 3 дня" and period.get_selected_id() == Constants.JournalExportPeriod.THREE_DAYS, "The export defaults to the last three days")
			tests.check(not (dialog.get_node("%Copy") as Button).is_visible_in_tree(), "File export only offers downloading")
			await story.click(dialog.get_node("%Close") as Button)
			tests.check(not story.shell.dialog_manager.is_open and not story.shell.journal_screen.export_dialog.visible, "Closing the modal does not start an export")
			await story.click(story.shell.journal_screen.log_export)
			dialog = story.shell.dialog_manager.current_dialog
			story.resize(Vector2i(390, 844))
			await story.frames()
			await story.capture("logs-export-phone")
			story.resize(Vector2i(320, 480))
			await story.frames()
			period_field = dialog.get_node("%Period") as KitSelectField
			period = period_field.select
			var download: Button = dialog.get_node("%Download") as Button
			await story.click(period)
			var choices: ItemList = period.choices
			tests.check(choices.is_visible_in_tree(), "The export period list opens")
			await story.capture("logs-export-periods-inline")
			await story.key(KEY_ESCAPE)
			tests.check(not choices.is_visible_in_tree() and period.text == "За 3 дня" and story.shell.dialog_manager.is_open, "Escape collapses the list without changing the selected period")
			await story.click(period)
			await story.key(KEY_UP)
			await story.key(KEY_UP)
			await story.key(KEY_ENTER)
			tests.check(not choices.is_visible_in_tree() and period.text == "За последние 6 часов", "Selecting six hours collapses the inline list")
			story.resize(Vector2i(1280, 800))
			await story.frames()
			await story.click(download)
			if not await story.until(func() -> bool: return story.shell.journal_screen.export_dialog.visible, "The journal export is loaded from the backend"):
				return
			_export_filename = story.shell.journal_screen.export_dialog.current_file
			var prefix: String = "tungo-%s-%s_" % [Constants.VERSION, Time.get_date_string_from_system()]
			var clock: RegEx = RegEx.create_from_string(r"^\d{2}-\d{2}-\d{2}\.\d{3}\.txt$")
			tests.check(_export_filename.begins_with(prefix) and clock.search(_export_filename.trim_prefix(prefix)) != null, "The export name includes the version, local date, time and milliseconds")
			var export_path: String = _directory.path_join(_export_filename)
			await story.key(KEY_ENTER, story.shell.journal_screen.export_dialog)
			var exported: String = FileAccess.get_file_as_string(export_path)
			tests.check(exported.begins_with("["), "The text file starts directly with a journal entry")
			tests.check(exported.contains("Interface opened: version=" + Constants.VERSION) and exported.contains("TunGo backend started: version="), "Export preserves the interface and backend versions")
			tests.check(exported.contains("[DEBUG] [HTTP ·") and exported.contains("Тестовый профиль") and story.shell.notice_overlay.alert.message_label.text == "Логи сохранены.", "Download saves logs for the chosen period independently of search")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			await story.click(story.shell.journal_screen.log_export)
			dialog = story.shell.dialog_manager.current_dialog
			await story.click(dialog.get_node("%Download") as Button)
			if not await story.until(func() -> bool: return story.shell.journal_screen.export_dialog.visible, "A second export opens the save dialog"):
				return
			tests.check(story.shell.journal_screen.export_dialog.current_file != _export_filename, "Consecutive exports have distinct names")
			await story.key(KEY_ESCAPE, story.shell.journal_screen.export_dialog)
			if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				var clipboard: String = DisplayServer.clipboard_get()
				await story.click(story.shell.journal_screen.log_copy)
				dialog = story.shell.dialog_manager.current_dialog
				period_field = dialog.get_node("%Period") as KitSelectField
				period = period_field.select
				tests.check(period.item_count == 4 and period.get_selected_id() == Constants.JournalExportPeriod.HOUR, "Copy offers four periods and defaults to one hour")
				for index: int in period.item_count:
					tests.check(period.get_item_text(index) == periods[index], "Copy and download use the same period labels")
				tests.check(not (dialog.get_node("%Download") as Button).is_visible_in_tree(), "Copy does not offer a file download")
				await story.click(period)
				await story.capture("logs-copy")
				await story.key(KEY_DOWN)
				await story.key(KEY_DOWN)
				await story.key(KEY_ENTER)
				tests.check(period.text == "С запуска приложения", "The application launch period is reachable")
				await story.click(dialog.get_node("%Copy") as Button)
				await story.until(func() -> bool: return story.shell.notice_overlay.alert.message_label.text == "Логи скопированы.", "Clipboard export confirms copying the selected period")
				var copied: String = DisplayServer.clipboard_get()
				tests.check(copied.begins_with("[") and copied.contains("Тестовый профиль"), "Clipboard contains journal entries without an export header, even with no matches on screen")
				DisplayServer.clipboard_set(clipboard)
				await story.click(story.shell.notice_overlay.alert.dismiss)
			await story.type_text(story.shell.journal_screen.log_search, "", true)
			await story.key(KEY_BACKSPACE)
			await story.scroll_to_top(story.shell.journal_screen.log_scroll)
			previous = _operations
			await story.click(story.shell.journal_screen.log_clear)
			await story.until(func() -> bool: return _operations > previous and story.shell.journal_screen.log_text.text.is_empty(), "Clear journal is confirmed by the native backend")
			tests.check(story.shell.journal_screen.log_text.text.is_empty() and not story.shell.notice_overlay.alert.visible, "The journal reader reflects clearing without a backend rejection")
			await story.click(story.shell.nav_profiles)
			var row: ProfileRow = story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow
			tests.check(row.transport_badge.accessibility_name == "WSS", "The imported profile identifies its WSS transport")
			await story.click(row.edit_button)
			dialog = story.shell.dialog_manager.current_dialog
			await story.capture("profiles-edit-desktop")
			var name_field: LineEdit = dialog.get_node("%ProfileName") as LineEdit
			tests.check(name_field.text == "Тестовый профиль", "The edit dialog opens with the current name")
			await story.type_text(name_field, "Рабочий профиль", true)
			await story.click(dialog.get_node("%Manual") as Button)
			await story.type_text(dialog.get_node("%Content") as TextEdit, PROFILE.content(true))
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return not story.shell.dialog_manager.is_open and story.shell.home.profile.get_item_text(0) == "Рабочий профиль", "The renamed profile is confirmed by the service and updates Home"):
				return
			row = story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow
			tests.check(row.title_label.text == "Рабочий профиль" and row.endpoint_label.text == "udp://example.invalid:9090" and row.transport_badge.accessibility_name == "UDP", "The list shows the confirmed name, UDP endpoint and transport badge")
			await story.click(row.delete_button)
			var title: Label = story.shell.dialog_manager.current_dialog.get_node("%Title") as Label
			tests.check(title.is_visible_in_tree() and title.text == "Удалить профиль «Рабочий профиль»?", "Confirmation identifies the renamed profile")
			await story.capture("delete-profile")
			tests.check(story.shell.dialog_manager.is_open, "Requesting deletion first shows a confirmation action")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(story.can_press_center(row.edit_button) and not story.shell.dialog_manager.is_open, "Cancel preserves the profile on screen")
			await story.click(row.delete_button)
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Confirm") as Button)
			await story.until(func() -> bool: return story.shell.profiles_page.profiles_empty.is_visible_in_tree(), "Confirmed deletion restores the empty profile list")
			await story.click(story.shell.nav_home)
			tests.check(story.shell.home.power.text == "Добавить профиль" and story.shell.home.profile.disabled and story.shell.home.add_profile.is_visible_in_tree(), "Deleting the last profile keeps the import action and disables selection")
		)
	)
	await tests.finish()


func _cleanup() -> void:
	if _started and not _stopped:
		SB.vpn_shutdown_requested.emit()
		await story.until(func() -> bool: return _stopped, "The fixture's backend acknowledges shutdown")
	await story.cleanup()
	if not _directory.is_empty():
		await story.until(func() -> bool: return not FileAccess.file_exists(_directory.path_join("runtime/tungo-instance-lock.json")), "The fixture's runtime endpoint is released")
		var paths: Array[String] = ["data/tungo.db", "data/tungo.db-journal", "runtime/control.lock", "data", "runtime", ""]
		if not _export_filename.is_empty():
			paths.push_front(_export_filename)
		for path: String in paths:
			var target: String = _directory.path_join(path)
			if FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target):
				var result: Error = DirAccess.remove_absolute(target)
				if result != OK:
					tests.check(false, "Cannot clean this fixture's path: " + path)

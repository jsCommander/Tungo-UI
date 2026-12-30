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
		await tests.it("User exports diagnostic records for the chosen period and clears the journal", func() -> void:
			story.data.log_entry({"message": "Earlier connection", "profile_name": "Работа"})
			if not await story.open(Vector2i(1280, 800)):
				return
			await story.click(story.shell.nav_logs)
			var screen: JournalScreen = story.shell.journal_screen
			var logs: RichTextLabel = screen.log_text
			await story.until(func() -> bool: return logs.get_parsed_text().contains("Interface opened"), "Startup entries are available")
			story.shell.journal_screen.export_dialog.use_native_dialog = false
			story.shell.journal_screen.export_dialog.root_subfolder = story.directory
			await story.type_text(story.shell.journal_screen.log_search, "no matches in this view")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().is_empty() and not story.shell.journal_screen.log_export.disabled, "Export stays available when the view filters hide all records")
			await story.click(story.shell.journal_screen.log_export)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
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
			var export_filename: String = story.shell.journal_screen.export_dialog.current_file
			var prefix: String = "tungo-%s-%s_" % [Constants.VERSION, Time.get_date_string_from_system()]
			var clock: RegEx = RegEx.create_from_string(r"^\d{2}-\d{2}-\d{2}\.\d{3}\.txt$")
			tests.check(export_filename.begins_with(prefix) and clock.search(export_filename.trim_prefix(prefix)) != null, "The export name includes the version, local date, time and milliseconds")
			var export_path: String = story.directory.path_join(export_filename)
			await story.key(KEY_ENTER, story.shell.journal_screen.export_dialog)
			if not await story.until(func() -> bool: return FileAccess.file_exists(export_path), "File saved inside the isolated directory"):
				return
			var exported: String = FileAccess.get_file_as_string(export_path)
			tests.check(exported.begins_with("["), "The text file starts directly with a journal entry")
			tests.check(exported.contains("Interface opened: version=" + Constants.VERSION) and exported.contains("TunGo backend started: version="), "Export preserves the interface and backend versions")
			tests.check(story.shell.notice_overlay.alert.message_label.text == "Логи сохранены.", "User sees the save confirmation")
			var earlier: int = exported.find("Earlier connection")
			tests.check(earlier >= 0 and earlier < exported.find("TunGo backend started"), "The file includes earlier activity in chronological order despite the empty search")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			await story.click(story.shell.journal_screen.log_export)
			dialog = story.shell.dialog_manager.current_dialog
			await story.click(dialog.get_node("%Download") as Button)
			if not await story.until(func() -> bool: return story.shell.journal_screen.export_dialog.visible, "A second export opens the save dialog"):
				return
			tests.check(story.shell.journal_screen.export_dialog.current_file != export_filename, "Consecutive exports have distinct names")
			await story.key(KEY_ESCAPE, story.shell.journal_screen.export_dialog)
			if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				var clipboard: String = DisplayServer.clipboard_get()
				await story.click(screen.log_copy)
				dialog = story.shell.dialog_manager.current_dialog
				period = (dialog.get_node("%Period") as KitSelectField).select
				tests.check(period.item_count == 4 and period.text == "За последний час", "Clipboard defaults to the last hour")
				await story.click(period)
				await story.key(KEY_DOWN)
				await story.key(KEY_DOWN)
				await story.key(KEY_ENTER)
				tests.check(period.text == "С запуска приложения", "User limits the copy to this launch")
				await story.click(dialog.get_node("%Copy") as Button)
				await story.until(func() -> bool: return story.shell.notice_overlay.alert.message_label.text == "Логи скопированы.", "Clipboard confirms copying")
				var copied: String = DisplayServer.clipboard_get()
				DisplayServer.clipboard_set(clipboard)
				tests.check(copied.begins_with("[") and copied.contains("Interface opened") and not copied.contains("Earlier connection"), "Copied text contains only this launch, without a header")
				await story.click(story.shell.notice_overlay.alert.dismiss)
			await story.type_text(screen.log_search, "", true)
			await story.key(KEY_BACKSPACE)
			if not await story.until(func() -> bool: return logs.get_parsed_text().contains("Interface opened"), "Removing search restores records"):
				return
			await story.click(story.shell.journal_screen.log_clear)
			if not await story.until(func() -> bool: return logs.get_parsed_text().is_empty(), "The journal is empty after clearing"):
				return
			await story.click(story.shell.nav_home)
			await story.click(story.shell.nav_logs)
			tests.check(not logs.get_parsed_text().contains("Interface opened") and not story.shell.notice_overlay.alert.visible, "Cleared records stay gone")
		)
	)
	await tests.finish()

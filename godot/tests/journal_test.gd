extends Node

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		get_window().gui_embed_subwindows = true
		_run.call_deferred()

# --- Private ---

func _open_filters() -> JournalFilterGroup:
	await story.click(story.shell.journal_screen.log_filters_button)
	return story.shell.dialog_manager.current_dialog.get_node("%Filters") as JournalFilterGroup


func _apply_filters() -> void:
	await story.click(story.shell.dialog_manager.current_dialog.get_node("%Apply") as Button)


func _run() -> void:
	await tests.describe("Journal", func() -> void:
		await tests.it("shows the latest records in one list and searches beyond the preview", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_logs)
			await story.click(story.shell.journal_screen.log_follow)
			for index: int in range(1, 506):
				story.journal_entries.append(JournalEntry.from_wire({
					"id": index, "time": "%03d" % index, "level": "info",
					"source": "SERVICE", "message": "Запись журнала %03d" % index,
				}))
			story.present_journal()
			await story.frames()
			var filters: JournalFilterGroup = await _open_filters()
			var recent_count: KitSelect = filters.recent_count
			tests.check(filters.period_field.select.get_selected_id() == Constants.JournalExportPeriod.APP_START, "The viewer starts at application launch")
			await story.capture("logs-filters-desktop")
			var text: String = story.shell.journal_screen.log_text.get_parsed_text()
			tests.check(text.contains("Запись журнала 505") and text.contains("Запись журнала 006") and not text.contains("Запись журнала 005") and recent_count.get_selected_id() == 500, "The list defaults to 500 records")
			await story.choose(recent_count, 0)
			await _apply_filters()
			text = story.shell.journal_screen.log_text.get_parsed_text()
			tests.check(text.contains("Запись журнала 406") and not text.contains("Запись журнала 405"), "The last 100 option fetches a shorter slice")
			filters = await _open_filters()
			await story.choose(filters.recent_count, 3)
			await _apply_filters()
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().contains("Запись журнала 001"), "The last 5000 option loads records that were outside the shorter slice")
			filters = await _open_filters()
			await story.choose(filters.recent_count, 0)
			await _apply_filters()
			await story.type_text(story.shell.journal_screen.log_search, "Запись журнала 001")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().ends_with("Запись журнала 001 · source=service"), "Search can find older records outside the preview")
		)

		await tests.it("combines typed search with the selected source without hiding severity levels", func() -> void:
			await story.open(Vector2i(1280, 800))
			story.journal_entries = [
				JournalEntry.from_wire({"time": "00:00", "level": "info", "source": "CORE", "message": "Connected"}),
				JournalEntry.from_wire({"time": "00:01", "level": "error", "source": "CORE", "message": "Server unavailable"}),
				JournalEntry.from_wire({"time": "00:02", "level": "info", "source": "CORE", "message": "Server retry"}),
				JournalEntry.from_wire({"time": "00:03", "level": "info", "source": "SERVICE", "message": "Server status received"}),
			]
			story.present_journal()
			await story.click(story.shell.nav_logs)
			var filters: JournalFilterGroup = await _open_filters()
			await story.menu_item(filters.source, 2)
			await story.key(KEY_ESCAPE, filters.source.get_popup())
			await _apply_filters()
			await story.type_text(story.shell.journal_screen.log_search, "SERVER")
			var expected: String = "[00:01] [ERROR] [CORE] Server unavailable · source=core\n[00:02] [INFO] [CORE] Server retry · source=core"
			tests.check(story.shell.journal_screen.log_text.get_parsed_text() == expected, "Search and CORE source preserve order while excluding SERVICE and UI entries")
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.nav_logs)
			var reopened: JournalScreen = story.shell.journal_screen
			tests.check(reopened.log_search.text == "SERVER" and reopened.log_text.get_parsed_text() == expected, "Returning to the journal preserves its search and source filter")
			await story.type_text(story.shell.journal_screen.log_search, " missing")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().is_empty(), "A query with no matches shows no invented entries")
		)

		await tests.it("follows new entries without freezing collection when following is off", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_logs)
			var filters: JournalFilterGroup = await _open_filters()
			await story.menu_item(filters.source, 0)
			await story.menu_item(filters.source, 1)
			await story.key(KEY_ESCAPE, filters.source.get_popup())
			await _apply_filters()
			tests.check(story.shell.journal_screen.log_follow.button_pressed, "Following is enabled by default")
			await story.click(story.shell.journal_screen.log_follow)
			for index: int in 120:
				story.journal_entries.append(JournalEntry.from_wire({"time": "%03d" % index, "level": "info", "source": "SERVICE", "message": "Journal entry %d" % index}))
			story.present_journal()
			await story.frames()
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().contains("Journal entry 119") and story.shell.journal_screen.log_scroll.scroll_vertical == 0, "New records arrive while following is off without moving the reader")
			await story.click(story.shell.journal_screen.log_follow)
			var bar: VScrollBar = story.shell.journal_screen.log_scroll.get_v_scroll_bar()
			tests.check(absf(bar.value - (bar.max_value - bar.page)) <= 1.0, "Enabling follow reaches the end of the log panel")
			story.journal_entries.append(JournalEntry.from_wire({"time": "121", "level": "info", "source": "SERVICE", "message": "Latest entry"}))
			story.present_journal()
			await story.frames()
			tests.check(absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and story.shell.journal_screen.log_text.get_parsed_text().ends_with("Latest entry · source=service"), "Following advances after another backend update")
			var bottom: int = story.shell.journal_screen.log_scroll.scroll_vertical
			await story.wheel_up(story.shell.journal_screen.log_search)
			tests.check(story.shell.journal_screen.log_scroll.scroll_vertical == bottom and story.shell.journal_screen.log_follow.button_pressed, "Scrolling over the toolbar does not move the log panel or stop following")
			await story.wheel_up(story.shell.journal_screen.log_scroll)
			tests.check(story.shell.journal_screen.log_scroll.scroll_vertical < bottom and not story.shell.journal_screen.log_follow.button_pressed and story.shell.page_scroll.scroll_vertical == 0, "Scrolling older records stops following without scrolling the page")
		)

		await tests.it("does not offer a partial diagnostic export when the service is unavailable", func() -> void:
			await story.open(Vector2i(1280, 800))
			story.journal_entries = [
				JournalEntry.from_wire({"time": "00:00", "level": "info", "source": "CORE", "message": "Тестовая запись ядра"}),
			]
			story.present_journal()
			await story.click(story.shell.nav_logs)
			story.view.synchronized = false
			story.shell.present(story.view)
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().contains("Тестовая запись ядра") and story.shell.journal_screen.log_export.disabled, "Cached records remain readable while a complete export is unavailable")
			await story.click(story.shell.journal_screen.log_export)
			tests.check(not story.shell.dialog_manager.is_open and not story.shell.journal_screen.export_dialog.visible, "A click cannot create a partial diagnostic file")
		)

		await tests.it("shows recoverable connection errors and stale status through the alert component", func() -> void:
			await story.open()
			story.view.synchronized = false
			story.view.sync_message = "Связь с VPN-службой потеряна. Повторяем подключение."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.notice_overlay.alert.is_visible_in_tree() and story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Предупреждение:") and not story.shell.home.power.button_pressed, "A stale status shows a warning, not a fictional VPN connection")
			await story.capture("alert-warning-dark")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			tests.check(not story.shell.notice_overlay.alert.visible and story.shell.home.power.disabled, "Closing the warning keeps connection controls disabled until the service responds")
			story.view.synchronized = true
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 502})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.notice_overlay.alert.is_visible_in_tree() and story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Ошибка:") and not story.shell.home.power.button_pressed, "A new connection error remains visible and dismissible")
			await story.frames()
			await story.capture("alert-error-light")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			tests.check(not story.shell.notice_overlay.alert.visible and story.connections == 0, "Closing an error neither connects nor changes backend status")
		)

		await tests.it("keeps the journal search when dismissing a warning and cancelling filters", func() -> void:
			await story.open(Vector2i(320, 640))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_logs)
			await story.click(story.shell.journal_screen.log_follow)
			await story.scroll_to_top(story.shell.journal_screen.log_scroll)
			for button: Button in [story.shell.journal_screen.log_export, story.shell.journal_screen.log_copy, story.shell.journal_screen.log_clear]:
				tests.check(button.is_visible_in_tree() and not button.accessibility_name.is_empty(), "Journal actions have accessible names on a narrow phone")
			await story.type_text(story.shell.journal_screen.log_search, "APP")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().contains("[UI/APP]"), "Compact search still filters the records")
			story.view.synchronized = false
			story.view.sync_message = "Нет связи со службой. Повторяем подключение."
			story.shell.present(story.view)
			await story.frames()
			await story.capture("journal-icons-narrow-alert")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			tests.check(not story.shell.notice_overlay.alert.visible and story.shell.journal_screen.log_search.text == "APP", "Dismissing the service warning preserves the journal search")
			await story.capture("journal-icons-narrow")
			story.resize(Vector2i(320, 480))
			await story.frames()
			await story.click(story.shell.journal_screen.log_filters_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			if not tests.check(dialog != null, "Filters open on a small phone"):
				return
			var filters: JournalFilterGroup = dialog.get_node("%Filters") as JournalFilterGroup
			var selector: KitSelect = filters.recent_count
			await story.capture("filters-small")
			await story.choose(filters.period_field.select, 0)
			tests.check(filters.period_field.select.get_selected_id() == Constants.JournalExportPeriod.HOUR, "The last hour is selectable on a small phone")
			await story.click(selector)
			var popup: PopupPanel = selector.choices_popup
			tests.check(popup.visible, "The record count selector opens")
			await story.key(KEY_ESCAPE, popup)
			await story.click(dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.journal_screen.log_search.text == "APP", "Cancelling filters preserves the search")
		)

		await tests.it("distinguishes sources and severity while keeping log contents literal", func() -> void:
			await story.open()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_logs)
			await story.click(story.shell.journal_screen.log_follow)
			story.journal_entries = [
				JournalEntry.from_wire({"time": "00:00", "level": "info", "source": "CORE", "component": "CLIENT", "message": "starting client"}),
				JournalEntry.from_wire({"time": "00:01", "level": "info", "source": "SERVICE", "message": "Запрошено подключение"}),
				JournalEntry.from_wire({"time": "00:02", "level": "warn", "source": "CORE", "message": "session error, reconnecting"}),
				JournalEntry.from_wire({"time": "00:03", "level": "error", "source": "CORE", "message": "[color=green]literal error[/color]"}),
				JournalEntry.from_wire({"time": "00:04", "level": "info", "source": "IPC", "message": "Локальный канал открыт"}),
				JournalEntry.from_wire({"time": "00:05", "level": "debug", "source": "CORE", "message": "Debug detail"}),
			]
			story.present_journal()
			await story.frames()
			var text: String = story.shell.journal_screen.log_text.get_parsed_text()
			tests.check(text.contains("[UI/") and text.contains("[CORE/CLIENT]") and text.contains("[SERVICE]") and text.contains("[color=green]literal error[/color]"), "Origins are labeled and log text cannot inject color markup")
			tests.check(text.contains("source=core.client") and text.contains("source=service") and text.contains("source=ui."), "Every visible subsystem identifies its source")
			tests.check(text.contains("reconnecting") and not text.contains("Debug detail") and not text.contains("[IPC]"), "Default filters show INFO, WARN and ERROR without DEBUG or legacy IPC")
			await story.capture("journal-sources")
			await story.click(story.shell.journal_screen.log_filters_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var filters: JournalFilterGroup = dialog.get_node("%Filters") as JournalFilterGroup
			await story.menu_item(filters.source, 0)
			await story.menu_item(filters.source, 2)
			await story.key(KEY_ESCAPE, filters.source.get_popup())
			await story.menu_item(filters.level, 0)
			await story.menu_item(filters.level, 1)
			await story.menu_item(filters.level, 2)
			await story.capture("journal-multi-select")
			await story.key(KEY_ESCAPE, filters.level.get_popup())
			await story.choose(filters.recent_count, 2)
			await story.choose(filters.period_field.select, filters.period_field.select.get_item_index(Constants.JournalExportPeriod.LAST_SESSION))
			await story.capture("logs-filters-phone")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text() == text, "Edits in the dialog do not filter the logs before Apply")
			await story.click(dialog.get_node("%Apply") as Button)
			var filtered: String = story.shell.journal_screen.log_text.get_parsed_text()
			tests.check(filtered.contains("[CORE] [color=green]literal error[/color]") and filtered.contains("Debug detail") and not filtered.contains("[UI/") and not filtered.contains("reconnecting"), "The modal applies one source and two selected severity levels")
			await story.click(story.shell.journal_screen.log_filters_button)
			dialog = story.shell.dialog_manager.current_dialog
			filters = dialog.get_node("%Filters") as JournalFilterGroup
			tests.check(filters.source_field.selection() == PackedStringArray(["CORE"]) and filters.level_field.selection() == PackedStringArray(["DEBUG", "ERROR"]) and filters.recent_count.get_selected_id() == 1000, "Reopening the modal restores sources, levels and record count")
			tests.check(filters.period_field.select.get_selected_id() == Constants.JournalExportPeriod.LAST_SESSION, "Reopening Filters restores the last VPN session period")
			await story.menu_item(filters.source, 0)
			await story.key(KEY_ESCAPE, filters.source.get_popup())
			await story.click(dialog.get_node("%Cancel") as Button)
			tests.check(story.shell.journal_screen.log_text.get_parsed_text() == filtered, "Cancel leaves the active filters unchanged")
		)
	)
	await tests.finish()

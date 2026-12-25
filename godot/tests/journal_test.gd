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
			tests.check(filters.period_field.select.get_selected_id() == Constants.JournalExportPeriod.RUN, "The viewer starts with the current service run")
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
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().ends_with("Запись журнала 001"), "Search can find older records outside the preview")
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
			tests.check(story.fits(story.shell.journal_screen.log_filters_button) and story.shell.journal_screen.log_filters_button.global_position.y == story.shell.journal_screen.log_search.global_position.y and story.shell.journal_screen.log_export.global_position.y >= story.shell.journal_screen.log_search.get_global_rect().end.y and not story.shell.journal_screen.log_export.text.is_empty(), "Desktop shows a filter button beside search and labeled actions below")
			for control: Control in [story.shell.journal_screen.log_search, story.shell.journal_screen.log_filters_button, story.shell.journal_screen.log_export, story.shell.journal_screen.log_follow]:
				tests.check(is_equal_approx(control.size.y, 44.0), "Standard text field, selector, action and checkbox share the Medium height")
			tests.check(story.shell.journal_screen.log_follow.global_position.y == story.shell.journal_screen.log_export.global_position.y and story.shell.journal_screen.log_follow.get_global_rect().end.x <= story.shell.journal_screen.log_export.global_position.x and story.shell.journal_screen.log_export.get_global_rect().end.x <= story.shell.journal_screen.log_clear.global_position.x, "The action row orders autoscroll, export and clear")
			await story.type_text(story.shell.journal_screen.log_search, "SERVER")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text() == "[00:01] [ERROR] [CORE] Server unavailable\n[00:02] [INFO] [CORE] Server retry", "Search and CORE source preserve order while excluding SERVICE and UI entries")
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.nav_logs)
			var reopened: JournalScreen = story.shell.journal_screen
			tests.check(reopened.log_search.text == "SERVER" and reopened.log_text.get_parsed_text() == "[00:01] [ERROR] [CORE] Server unavailable\n[00:02] [INFO] [CORE] Server retry", "Returning to the journal preserves its search and source filter")
			await story.type_text(story.shell.journal_screen.log_search, " missing")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().is_empty(), "A query with no matches shows no invented entries")
			story.resize(Vector2i(610, 700))
			await story.frames()
			tests.check(story.fits(story.shell.journal_screen.log_search) and story.fits(story.shell.journal_screen.log_filters_button), "Search and Filters fit beside a narrow desktop sidebar")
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
			tests.check(absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and story.shell.journal_screen.log_text.get_parsed_text().ends_with("Latest entry"), "Following advances after another backend update")
			var bottom: int = story.shell.journal_screen.log_scroll.scroll_vertical
			var search_position: Vector2 = story.shell.journal_screen.log_search.global_position
			await story.wheel_up(story.shell.journal_screen.log_search)
			tests.check(story.shell.journal_screen.log_scroll.scroll_vertical == bottom and story.shell.journal_screen.log_follow.button_pressed, "Scrolling over the toolbar does not move the log panel or stop following")
			await story.wheel_up(story.shell.journal_screen.log_scroll)
			tests.check(story.shell.journal_screen.log_scroll.scroll_vertical < bottom and not story.shell.journal_screen.log_follow.button_pressed and story.shell.journal_screen.log_search.global_position == search_position and story.shell.page_scroll.scroll_vertical == 0, "Only the log panel scrolls and the toolbar stays in place")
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
			var idle_content: Rect2 = story.shell.page_scroll.get_global_rect()
			var idle_scope: Rect2 = story.shell.home.scope.get_global_rect()
			var idle_power: Rect2 = story.shell.home.power.get_global_rect()
			var navigation_position: Vector2 = story.shell.navigation.global_position
			story.view.synchronized = false
			story.view.sync_message = "Связь с VPN-службой потеряна. Повторяем подключение."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(story.shell.notice_overlay.alert) and story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Предупреждение:") and not story.shell.home.power.button_pressed, "A stale status shows a warning, not a fictional VPN connection")
			tests.check(story.shell.page_scroll.get_global_rect().is_equal_approx(idle_content) and story.shell.home.scope.get_global_rect().is_equal_approx(idle_scope) and story.shell.home.power.get_global_rect().is_equal_approx(idle_power), "The toast changes neither the page bounds nor the CRT or power button")
			tests.check(story.shell.notice_overlay.alert.get_global_rect().end.y <= navigation_position.y and story.shell.navigation.global_position == navigation_position, "The toast stays above the fixed phone navigation")
			await story.capture("alert-warning-dark")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			tests.check(story.shell.page_scroll.get_global_rect().is_equal_approx(idle_content), "Dismissing the toast leaves the page unchanged")
			story.view.synchronized = true
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 502})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(story.shell.notice_overlay.alert) and story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Ошибка:") and not story.shell.home.power.button_pressed, "A new connection error remains visible and dismissible")
			tests.check(story.shell.page_scroll.get_global_rect().is_equal_approx(idle_content) and story.shell.home.scope.get_global_rect().is_equal_approx(idle_scope), "A multiline error also leaves the CRT and page in place")
			await story.frames()
			await story.capture("alert-error-light")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			tests.check(not story.shell.notice_overlay.alert.visible and story.connections == 0, "Closing an error neither connects nor changes backend status")
		)

		await tests.it("keeps filters and the separate icon action row reachable on a narrow phone", func() -> void:
			await story.open(Vector2i(320, 640))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_logs)
			await story.click(story.shell.journal_screen.log_follow)
			await story.scroll_to_top(story.shell.journal_screen.log_scroll)
			tests.check(story.fits(story.shell.journal_screen.log_filters_button) and story.shell.journal_screen.log_filters_button.global_position.y == story.shell.journal_screen.log_search.global_position.y, "Mobile shows a single filter button beside search")
			for button: Button in [story.shell.journal_screen.log_export, story.shell.journal_screen.log_clear]:
				tests.check(story.fits(button) and button.global_position.y >= story.shell.journal_screen.log_search.get_global_rect().end.y and button.text.is_empty() and button.icon != null and button.size.x >= 44 and button.size.y >= 44 and not button.tooltip_text.is_empty() and not button.accessibility_name.is_empty(), "The icon action below search is identifiable and has a reachable 44px touch target: " + button.tooltip_text)
			await story.type_text(story.shell.journal_screen.log_search, "APP")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text().contains("[UI/APP]"), "Compact search still filters the records")
			story.view.synchronized = false
			story.view.sync_message = "Нет связи со службой. Повторяем подключение."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(story.shell.notice_overlay.alert.dismiss) and story.fits(story.shell.journal_screen.log_filters_button) and story.fits(story.shell.journal_screen.log_export) and story.shell.notice_overlay.alert.get_global_rect().position.y > story.shell.journal_screen.log_export.get_global_rect().end.y, "A narrow multiline toast leaves the journal controls accessible above it")
			await story.capture("journal-icons-narrow-alert")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			await story.capture("journal-icons-narrow")
			story.resize(Vector2i(320, 480))
			await story.frames()
			await story.click(story.shell.journal_screen.log_filters_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			tests.check(dialog != null and story.fits(dialog.get_node("%Apply") as Button), "Apply stays visible at 320×480")
			var filters: JournalFilterGroup = dialog.get_node("%Filters") as JournalFilterGroup
			var selector: KitSelect = filters.recent_count
			await story.capture("filters-small")
			await story.choose(filters.period_field.select, 0)
			tests.check(filters.period_field.select.get_selected_id() == Constants.JournalExportPeriod.HOUR, "The last hour is selectable on a small phone")
			tests.check(filters.period_field.select.get_global_rect().end.x == (dialog.get_node("%Apply") as Button).get_global_rect().end.x, "Filter fields align with the dialog actions")
			await story.click(selector)
			var popup: PopupPanel = selector.choices_popup
			tests.check(popup.visible and popup.position.y >= 0 and popup.position.y + popup.size.y < selector.get_screen_transform().origin.y, "The recent count menu opens above the selector and clear of Apply")
			await story.key(KEY_ESCAPE, popup)
			await story.click(dialog.get_node("%Cancel") as Button)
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
			await story.choose(filters.period_field.select, 1)
			await story.capture("logs-filters-phone")
			tests.check(story.shell.journal_screen.log_text.get_parsed_text() == text, "Edits in the dialog do not filter the logs before Apply")
			await story.click(dialog.get_node("%Apply") as Button)
			var filtered: String = story.shell.journal_screen.log_text.get_parsed_text()
			tests.check(filtered.contains("[CORE] [color=green]literal error[/color]") and filtered.contains("Debug detail") and not filtered.contains("[UI/") and not filtered.contains("reconnecting"), "The modal applies one source and two selected severity levels")
			await story.click(story.shell.journal_screen.log_filters_button)
			dialog = story.shell.dialog_manager.current_dialog
			filters = dialog.get_node("%Filters") as JournalFilterGroup
			tests.check(filters.source_field.selection() == PackedStringArray(["CORE"]) and filters.level_field.selection() == PackedStringArray(["DEBUG", "ERROR"]) and filters.recent_count.get_selected_id() == 1000, "Reopening the modal restores sources, levels and record count")
			tests.check(filters.period_field.select.get_selected_id() == Constants.JournalExportPeriod.RUN, "Reopening Filters restores the current session period")
			await story.menu_item(filters.source, 0)
			await story.key(KEY_ESCAPE, filters.source.get_popup())
			await story.click(dialog.get_node("%Cancel") as Button)
			tests.check(story.shell.journal_screen.log_text.get_parsed_text() == filtered, "Cancel leaves the active filters unchanged")
		)
	)
	await tests.finish()

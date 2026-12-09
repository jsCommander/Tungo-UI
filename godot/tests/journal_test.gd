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
	await tests.describe("Journal", func() -> void:
		await tests.it("combines typed search with the selected source without hiding severity levels", func() -> void:
			await story.open(Vector2i(1280, 800))
			story.view.logs = [
				VpnLogEntry.from_wire({"time": "00:00", "level": "info", "source": "CORE", "message": "Connected"}),
				VpnLogEntry.from_wire({"time": "00:01", "level": "error", "source": "CORE", "message": "Server unavailable"}),
				VpnLogEntry.from_wire({"time": "00:02", "level": "info", "source": "CORE", "message": "Server retry"}),
				VpnLogEntry.from_wire({"time": "00:03", "level": "info", "source": "SERVICE", "message": "Server status received"}),
			]
			story.shell.present(story.view)
			await story.click(story.shell.nav_logs)
			await story.choose(story.shell.log_source, 2)
			await story.type_text(story.shell.log_search, "SERVER")
			tests.check(story.shell.log_text.get_parsed_text() == "00:01  ERROR  [CORE] Server unavailable\n00:02  INFO  [CORE] Server retry", "Search and CORE source preserve order while excluding SERVICE and UI entries")
			await story.type_text(story.shell.log_search, " missing")
			tests.check(story.shell.log_text.get_parsed_text().is_empty(), "A query with no matches shows no invented entries")
		)

		await tests.it("follows new entries without freezing collection when following is off", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_logs)
			await story.choose(story.shell.log_source, 3)
			tests.check(story.shell.log_follow.button_pressed, "Following is enabled by default")
			await story.click(story.shell.log_follow)
			for index: int in 120:
				story.view.logs.append(VpnLogEntry.from_wire({"time": "%03d" % index, "level": "info", "source": "SERVICE", "message": "Journal entry %d" % index}))
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.log_text.get_parsed_text().contains("Journal entry 119") and story.shell.page_scroll.scroll_vertical == 0, "New records arrive while following is off without moving the reader")
			await story.click(story.shell.log_follow)
			var bar: VScrollBar = story.shell.page_scroll.get_v_scroll_bar()
			tests.check(absf(bar.value - (bar.max_value - bar.page)) <= 1.0, "Enabling follow reaches the actual end of the shared page")
			story.view.logs.append(VpnLogEntry.from_wire({"time": "121", "level": "info", "source": "SERVICE", "message": "Latest entry"}))
			story.shell.present(story.view)
			await story.frames()
			tests.check(absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and story.shell.log_text.get_parsed_text().ends_with("Latest entry"), "Following advances after another backend update")
		)

		await tests.it("saves the filtered UTF-8 snapshot and reports success in a dismissible alert", func() -> void:
			await story.open(Vector2i(1280, 800))
			var directory: String = ProjectSettings.globalize_path("res://temp/ui-review/journal-export-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			var path: String = directory.path_join("journal.log")
			if not tests.check(DirAccess.make_dir_recursive_absolute(directory) == OK, "The isolated export directory is writable"):
				return
			story.shell.export_dialog.use_native_dialog = false
			story.shell.export_dialog.current_dir = directory
			story.shell.export_dialog.current_file = "journal.log"
			story.view.logs = [
				VpnLogEntry.from_wire({"time": "00:00", "level": "info", "source": "CORE", "message": "Тестовая запись ядра"}),
				VpnLogEntry.from_wire({"time": "00:01", "level": "info", "source": "SERVICE", "message": "Другая запись"}),
			]
			story.shell.present(story.view)
			await story.click(story.shell.nav_logs)
			await story.choose(story.shell.log_source, 2)
			var expected: String = story.shell.log_text.get_parsed_text()
			await story.click(story.shell.log_export)
			# Incoming entries cannot change the snapshot selected for this save.
			story.view.logs.append(VpnLogEntry.from_wire({"time": "00:02", "level": "info", "source": "CORE", "message": "Запись после открытия диалога"}))
			story.shell.present(story.view)
			await story.key(KEY_ENTER, story.shell.export_dialog)
			tests.check(FileAccess.file_exists(path) and FileAccess.get_file_as_string(path) == expected and FileAccess.get_file_as_bytes(path).size() > 0, "Save writes the exact non-empty filtered UTF-8 snapshot")
			tests.check(story.fits(story.shell.alert) and story.shell.alert.message_label.text == "Журнал сохранён." and story.shell.alert.indicator.tooltip_text == "Готово", "Only a verified write produces a success alert")
			tests.check(story.shell.alert.get_global_rect().end.y <= story.shell.page_scroll.get_global_rect().position.y and not story.shell.alert.get_global_rect().intersects(story.shell.sidebar.get_global_rect()), "The desktop alert occupies the content column without covering the page or sidebar")
			await story.capture("journal-export-desktop")
			get_window().size = Vector2i(390, 844)
			await story.frames()
			tests.check(story.fits(story.shell.alert), "The success alert also fits on a phone")
			tests.check(story.shell.alert.get_global_rect().end.y <= story.shell.page_scroll.get_global_rect().position.y and story.fits(story.shell.log_search), "The phone journal keeps its heading and search below the success alert")
			await story.capture("journal-export-success")
			get_window().size = Vector2i(1280, 800)
			await story.frames()
			await story.click(story.shell.alert.dismiss)
			tests.check(not story.shell.alert.visible, "The alert can be dismissed without leaving the journal")
			await story.click(story.shell.log_export)
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.export_dialog.visible and not story.shell.log_export.disabled and not story.shell.alert.visible, "Cancel releases export without claiming a save")
			await story.type_text(story.shell.log_search, "no matching entry")
			tests.check(story.shell.log_export.disabled, "An empty filtered journal cannot create a zero-byte export")
			DirAccess.remove_absolute(path)
			DirAccess.remove_absolute(directory)
		)

		await tests.it("shows recoverable connection errors and stale status through the alert component", func() -> void:
			await story.open()
			var idle_content: Rect2 = story.shell.page_scroll.get_global_rect()
			var navigation_position: Vector2 = story.shell.bottom_navigation.global_position
			story.view.synchronized = false
			story.view.sync_message = "Связь с VPN-службой потеряна. Повторяем подключение."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(story.shell.alert) and story.shell.alert.indicator.tooltip_text == "Предупреждение" and not story.shell.power.button_pressed, "A stale status shows a warning, not a fictional VPN connection")
			tests.check(story.shell.alert.get_global_rect().end.y <= story.shell.page_scroll.get_global_rect().position.y and not story.shell.alert.get_global_rect().intersects(story.shell.window_header.get_global_rect()), "The alert has its own row below the header, never overlays the page")
			tests.check(story.shell.page_scroll.get_global_rect().end.y <= navigation_position.y and story.shell.bottom_navigation.global_position == navigation_position, "The reduced content area stays above the fixed phone navigation")
			await story.capture("alert-warning-dark")
			await story.click(story.shell.alert.dismiss)
			tests.check(story.shell.page_scroll.get_global_rect().is_equal_approx(idle_content), "Dismissing the alert removes its row and restores the original content area")
			story.view.synchronized = true
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": "fixture", "message": "Не удалось подключиться. Проверьте сеть и повторите попытку."})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(story.shell.alert) and story.shell.alert.indicator.tooltip_text == "Ошибка" and not story.shell.power.button_pressed, "A new connection error remains visible and dismissible")
			tests.check(story.shell.alert.get_global_rect().end.y <= story.shell.page_scroll.get_global_rect().position.y, "A multiline error also reserves height instead of covering the frog or controls")
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.frames()
			await story.capture("alert-error-light")
			await story.click(story.shell.alert.dismiss)
			tests.check(not story.shell.alert.visible and story.connections == 0, "Closing an error neither connects nor changes backend status")
		)

		await tests.it("keeps icon actions reachable beside search on a narrow phone", func() -> void:
			await story.open(Vector2i(320, 640))
			await story.click(story.shell.bottom_navigation.settings_button)
			await story.click(story.shell.section_logs)
			await story.click(story.shell.log_follow)
			for button: Button in [story.shell.log_copy, story.shell.log_export, story.shell.log_clear]:
				tests.check(story.fits(button) and button.text.is_empty() and button.icon != null and button.size.x >= 44 and button.size.y >= 44 and not button.tooltip_text.is_empty() and not button.accessibility_name.is_empty(), "The icon action is identifiable and has a reachable 44px touch target: " + button.tooltip_text)
			await story.type_text(story.shell.log_search, "APP")
			tests.check(story.shell.log_text.get_parsed_text().contains("[UI/APP]"), "The compact search still filters records next to the icon actions")
			story.view.synchronized = false
			story.view.sync_message = "Нет связи со службой. Повторяем подключение."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(story.shell.alert.dismiss) and story.fits(story.shell.log_source) and story.fits(story.shell.log_copy) and story.shell.alert.get_global_rect().end.y <= story.shell.page_scroll.get_global_rect().position.y, "A narrow multiline alert leaves the journal controls usable below it")
			await story.capture("journal-icons-narrow-alert")
			await story.click(story.shell.alert.dismiss)
			await story.capture("journal-icons-narrow")
		)

		await tests.it("distinguishes sources and severity while keeping log contents literal", func() -> void:
			await story.open()
			await story.click(story.shell.bottom_navigation.settings_button)
			await story.click(story.shell.section_logs)
			await story.click(story.shell.log_follow)
			story.view.logs = [
				VpnLogEntry.from_wire({"time": "00:00", "level": "info", "source": "CORE", "component": "CLIENT", "message": "starting client"}),
				VpnLogEntry.from_wire({"time": "00:01", "level": "info", "source": "SERVICE", "message": "Запрошено подключение"}),
				VpnLogEntry.from_wire({"time": "00:02", "level": "warn", "source": "CORE", "message": "session error, reconnecting"}),
				VpnLogEntry.from_wire({"time": "00:03", "level": "error", "source": "CORE", "message": "[color=green]literal error[/color]"}),
				VpnLogEntry.from_wire({"time": "00:04", "level": "info", "source": "IPC", "message": "Локальный канал открыт"}),
			]
			story.shell.present(story.view)
			await story.frames()
			var text: String = story.shell.log_text.get_parsed_text()
			tests.check(text.contains("[UI/") and text.contains("[CORE/CLIENT]") and text.contains("[SERVICE]") and text.contains("[color=green]literal error[/color]"), "Origins are labeled and log text cannot inject color markup")
			if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				var clipboard: String = DisplayServer.clipboard_get()
				await story.click(story.shell.log_copy)
				tests.check(DisplayServer.clipboard_get() == text, "Copy keeps source labels and literal messages without adding formatting markup")
				DisplayServer.clipboard_set(clipboard)
			await story.capture("journal-sources")
			await story.choose(story.shell.log_source, 1)
			tests.check(story.shell.log_text.get_parsed_text().contains("[UI/") and not story.shell.log_text.get_parsed_text().contains("[CORE"), "UI can be read separately from native core records")
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.choose(story.shell.log_source, 0)
			await story.capture("journal-sources-light")
		)
	)
	await tests.finish()

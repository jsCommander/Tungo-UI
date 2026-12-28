extends Node

# --- Constants ---

class ReleaseFixture extends VpnApiClient:
	var phase: String = "available"
	var extra_notes: String = ""

	func check_for_update(_current: String) -> Response:
		await get_tree().process_frame
		return Response.new(Outcome.OK, "", {
			"phase": phase, "version": "9.8.7",
			"notes_ru": "На экране обновления видны обе версии TunGo.\nНа телефоне кнопка диагностики занимает меньше места." + extra_notes,
			"notes_en": "Updates shows both versions of TunGo.\nThe diagnostics button takes less space on phones.",
		})

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		_run.call_deferred()

# --- Private ---

func _run() -> void:
	await tests.describe("Navigation and appearance", func() -> void:
		await tests.it("toggles sound once on a slightly moving click or tap", func() -> void:
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.open(Vector2i(390, 844))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_sound)
			var toggle: KitSwitch = story.shell.sound_page.sfx_toggle
			var point: Vector2 = toggle.get_global_rect().get_center() + Vector2(14, 0)
			await story.capture("sound-on-light")
			story.move_pointer(point)
			story.pointer_button(point, true)
			await story.frames(2)
			point -= Vector2(5, 1)
			story.move_pointer(point, true)
			story.pointer_button(point, false)
			await story.frames()
			tests.check(SD.sfx_muted and not toggle.button_pressed, "A small movement while clicking the thumb still turns sound off")
			await story.capture("sound-off-light")
			story.touch_mode()
			await story.tap(toggle)
			tests.check(not SD.sfx_muted and toggle.button_pressed, "Tapping the track turns sound back on")
			await story.swipe(toggle.get_global_rect().get_center(), -32.0)
			tests.check(toggle.button_pressed, "A vertical swipe leaves sound on")
			await story.swipe(toggle.get_global_rect().get_center() + Vector2(14, 0), 28.0, false, Vector2.LEFT)
			tests.check(SD.sfx_muted and not toggle.button_pressed, "Sliding the thumb left turns sound off")
		)

		await tests.it("keeps reports off until enabled and remembers the choice", func() -> void:
			await story.open(Vector2i(390, 844))
			story.view.reports_pending = 12
			story.view.reports_delivered = 3
			story.shell.present(story.view)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_reports)
			if not tests.check(story.shell.reports_page != null and not story.shell.dialog_manager.is_open and story.shell.page_title.text == "Отчёты об ошибках", "Error reports opens as a settings page"):
				return
			var toggle: KitSwitch = story.shell.reports_page.reports
			var page: ErrorReportsPage = story.shell.reports_page
			tests.check(page.pending.is_visible_in_tree() and page.pending.text == "12" and page.delivered.is_visible_in_tree() and page.delivered.text == "3", "Local and delivered counts appear while sending is off")
			tests.check(not toggle.button_pressed and not ApplicationSettings.from_wire({}).error_telemetry_enabled, "Error reports default to off even for older settings")
			await story.capture("reports-phone")
			await story.click(toggle)
			tests.check(SD.application_settings(0).to_wire()["error_telemetry_enabled"], "Reports can be enabled explicitly")
			story.view.reports_pending = 0
			story.view.reports_delivered = 15
			story.shell.present(story.view)
			tests.check(page.pending.text == "0" and page.delivered.text == "15", "Counters update while the page is open")
			await story.click(story.shell.back)
			await story.click(story.shell.settings_page.section_reports)
			tests.check(story.shell.reports_page.reports.button_pressed, "The saved choice stays on")
			await story.click(story.shell.reports_page.reports)
			tests.check(not SD.application_settings(0).to_wire()["error_telemetry_enabled"], "Turning reports off immediately updates preferences")
			await story.click(story.shell.back)
			await story.click(story.shell.settings_page.section_reports)
			tests.check(not story.shell.reports_page.reports.button_pressed, "The saved choice stays off")
			story.resize(Vector2i(1280, 800))
			await story.frames()
			await story.capture("reports-desktop")
			await story.click(story.shell.back)
			tests.check(story.shell.settings_page.is_visible_in_tree(), "Back returns to Settings")
		)

		await tests.it("dismisses an update after navigating to Logs without leaving the journal", func() -> void:
			await story.open(Vector2i(1280, 800))
			var shell: AppView = story.shell
			var api: ReleaseFixture = ReleaseFixture.new()
			story.app.add_child(api)
			await shell.check_startup_update(api)
			var alert: AppAlert = shell.notice_overlay.alert
			await story.click(shell.nav_logs)
			tests.check(shell.journal_screen.is_visible_in_tree() and alert.message_label.text.contains("9.8.7"), "Logs open while the update is available")
			await story.click(alert.dismiss)
			tests.check(not alert.visible and shell.journal_screen.is_visible_in_tree(), "Dismiss keeps the journal open")
		)

		await tests.it("offers desktop exit without the tray and allows cancellation", func() -> void:
			await story.open(Vector2i(900, 600))
			await story.click(story.shell.nav_settings)
			var button: Button = story.shell.settings_page.section_quit
			if not tests.check(button.is_visible_in_tree() and not button.disabled, "Quit is reachable in Settings"):
				return
			await story.capture("settings-quit")
			await story.click(button)
			if not tests.check(story.shell.dialog_manager.is_open, "Quit asks for confirmation"):
				return
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			tests.check((dialog.get_node("%Note") as Label).text == "При выходе VPN отключится.", "The dialog warns about disconnection")
			await story.capture("quit-confirmation")
			await story.click(dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and button.is_visible_in_tree() and story.disconnections == 0, "Cancel keeps Settings open without disconnecting")
		)

		await tests.it("reaches Settings actions using the keyboard", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			await story.click(story.shell.nav_settings)
			await story.key(KEY_TAB)
			var button: BaseButton = get_viewport().gui_get_focus_owner() as BaseButton
			if not tests.check(button != null and button.is_visible_in_tree() and not button.disabled, "Tab reaches an available action"):
				return
			await story.key(KEY_TAB)
			tests.check(get_viewport().gui_get_focus_owner() != button and get_viewport().gui_get_focus_owner() != null, "Tab moves focus to another control")
		)

		await tests.it("offers profile import on first launch and cancels without changing connection state", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			tests.check(story.shell.home.power.text == "Добавить профиль" and story.shell.home.hero_status.text == "Нет профилей", "An empty store offers import, not a fictional server or connection")
			tests.check(story.shell.home.profile.is_visible_in_tree() and story.shell.home.profile.disabled and story.shell.home.add_profile.is_visible_in_tree() and not story.shell.home.add_profile.disabled, "First launch keeps the selector disabled and enables import in the header")
			await story.capture("first-launch")
			await story.click(story.shell.home.power)
			tests.check(story.shell.dialog_manager.is_open, "The primary action opens profile import")
			await story.capture("import-sources")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.power.text == "Добавить профиль" and story.connections == 0, "Cancel returns to the unchanged empty Home page")
		)

		await tests.it("selects the last saved profile on a small phone", func() -> void:
			var previous_embedding: bool = get_window().gui_embed_subwindows
			get_window().gui_embed_subwindows = true
			await story.open(Vector2i(320, 480), 12)
			var shell: AppView = story.shell
			var selector: KitSelect = shell.home.profile
			var last: int = story.view.profiles.size() - 1
			await story.choose(selector, last)
			tests.check(SD.selected_profile_id == story.view.profiles[last].id and not selector.choices_popup.visible, "The last profile becomes active and the list closes")
			get_window().gui_embed_subwindows = previous_embedding
		)

		await tests.it("offers import when every saved profile is invalid", func() -> void:
			await story.open(Vector2i(390, 844), 1)
			story.view.profiles[0].invalid = true
			story.shell.present(story.view)
			await story.frames()
			var home: HomePage = story.shell.home
			tests.check(home.profile.disabled and home.profile.text == "Профиль VPN" and home.power.text == "Добавить профиль", "Home has no selectable invalid profile")
			await story.click(home.power)
			tests.check(story.connections == 0 and story.shell.dialog_manager.is_open, "The action opens import without attempting a connection")
			await story.key(KEY_ESCAPE)
		)

		await tests.it("opens every phone section from Settings and returns Home", func() -> void:
			await story.open(Vector2i(390, 844), 4)
			var shell: AppView = story.shell
			var transports: Array[String] = ["udp", "wss", "udp", "tcp"]
			var endpoints: Array[String] = ["udp://old.invalid:9090", "wss://example.invalid:443/ws", "udp://example.invalid:9090", "tcp://example.invalid:8080"]
			for index: int in transports.size():
				var profile: ProfileInfo = story.view.profiles[index]
				story.view.profiles[index] = ProfileInfo.from_wire({
					"id": profile.id, "name": profile.name, "endpoint": endpoints[index],
					"transport": transports[index],
					"invalid": index == 0,
				})
			shell.present(story.view)
			await story.capture("home-phone")
			var selector: KitSelect = shell.home.profile
			var popup: PopupPanel = selector.choices_popup
			tests.check(selector.accessibility_description == "WSS", "Home identifies the selected WSS transport")
			tests.check(selector.item_count == 3 and selector.get_item_text(0) == story.view.profiles[1].name, "Home skips the invalid saved selection")
			await story.choose(selector, 1)
			tests.check(not shell.home.power.disabled and SD.selected_profile_id == story.view.profiles[2].id, "Filtered choice maps to the correct profile ID")
			tests.check(selector.accessibility_description == "UDP", "Changing profiles updates the transport")
			await story.click(selector)
			tests.check(popup.visible, "The user can reopen the profile list")
			await story.capture("profile-selector-phone")
			if DisplayServer.get_name() != "headless":
				await story.click_select_option(selector, 2)
				tests.check(not popup.visible and selector.accessibility_description == "TCP", "Clicking an option commits the selection and closes the dropdown")
			else:
				popup.hide()
			story.view.snapshot.active_profile_id = story.view.profiles[2].id
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			shell.present(story.view)
			await story.click(shell.nav_settings)
			tests.check(not shell.home.home_header.is_visible_in_tree(), "The TunGo header only appears on Home")
			tests.check(shell.settings_page.settings_sections.is_visible_in_tree() and shell.page_title.text == "Настройки", "Settings show the section links")
			var links: Array[Button] = [
				shell.settings_page.section_appearance, shell.settings_page.section_profiles, shell.settings_page.section_logs,
				shell.settings_page.section_sound, shell.settings_page.section_update, shell.settings_page.section_about,
			]
			for link: Button in links:
				await story.click(link)
				tests.check(shell.page_title.is_visible_in_tree() and shell.nav_settings.button_pressed, "The chosen section has a readable header while Settings stays active")
				if link == shell.settings_page.section_logs:
					var bar: VScrollBar = shell.journal_screen.log_scroll.get_v_scroll_bar()
					tests.check(shell.journal_screen.log_text.is_visible_in_tree() and shell.journal_screen.log_follow.button_pressed and absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and shell.nav_settings.button_pressed, "The journal opens at the latest records with following enabled while Settings stays active")
				if link == shell.settings_page.section_sound:
					tests.check(shell.page_title.text == "Звук" and shell.sound_page.sfx_toggle.button_pressed, "Sound effects start enabled")
					await story.click(shell.sound_page.sfx_toggle)
					await story.click(shell.back)
					await story.click(shell.settings_page.section_sound)
					tests.check(not shell.sound_page.sfx_toggle.button_pressed, "Turning effects off survives leaving and reopening Sound")
					await story.click(shell.sound_page.sfx_toggle)
					tests.check(shell.sound_page.sfx_toggle.button_pressed, "Sound effects can be turned back on")
				if link == shell.settings_page.section_profiles:
					var row: ProfileRow = shell.profiles_page.profile_rows.get_child(0) as ProfileRow
					tests.check(row.status_badge.is_visible_in_tree() and row.status_badge.text == "Недействителен" and not row.edit_button.disabled and not row.delete_button.disabled, "Invalid profiles stay visible and editable")
					var active_row: ProfileRow = shell.profiles_page.profile_rows.get_child(2) as ProfileRow
					tests.check(active_row.status_badge.is_visible_in_tree() and active_row.status_badge.text == "Активен" and active_row.edit_button.disabled and active_row.delete_button.disabled, "Only the running profile is marked active and locked")
					for profile_index: int in transports.size():
						var profile_row: ProfileRow = shell.profiles_page.profile_rows.get_child(profile_index) as ProfileRow
						tests.check(profile_row.transport_badge.accessibility_name == transports[profile_index].to_upper(), "Each profile identifies its transport")
					await story.capture("profiles-phone")
					story.resize(Vector2i(1040, 700))
					await story.frames()
					tests.check(shell.nav_profiles.button_pressed, "Profiles stays active when switching to desktop navigation")
					await story.capture("profiles-desktop")
					story.resize(Vector2i(320, 480))
					await story.frames()
					await story.capture("profile-badges-small")
					await story.click(shell.profiles_import)
					tests.check(shell.dialog_manager.is_open, "Import opens from Profiles on a small phone")
					await story.key(KEY_ESCAPE)
					story.resize(Vector2i(390, 844))
					await story.frames()
				if link == shell.settings_page.section_about:
					tests.check(shell.about_page.about_version.is_visible_in_tree() and shell.about_page.about_version.text == "Версия " + str(ProjectSettings.get_setting("application/config/version")), "About shows the current application version")
					await story.capture("about")
				if link != shell.settings_page.section_about:
					await story.click(shell.back)
					tests.check(shell.settings_page.settings_sections.is_visible_in_tree() and not shell.profiles_import.is_visible_in_tree(), "The back arrow returns to Settings and hides the profile action")
				else:
					await story.click(shell.nav_settings)
			await story.capture("settings")
			await story.click(shell.nav_home)
			tests.check(shell.home.home_header.is_visible_in_tree() and shell.home.home_version.text == Constants.VERSION, "Home shows the TunGo header and release version")
			tests.check(shell.home.scope.mascot.is_visible_in_tree() and shell.nav_home.button_pressed and not shell.nav_settings.button_pressed, "Home restores the frog and exactly one active tab")
		)

		await tests.it("opens the available release from the startup notice", func() -> void:
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.open()
			var shell: AppView = story.shell
			var api: ReleaseFixture = ReleaseFixture.new()
			story.app.add_child(api)
			await shell.check_startup_update(api)
			var alert: AppAlert = shell.notice_overlay.alert
			if not await story.until(func() -> bool: return story.can_press_center(alert.message_label) and alert.message_label.text.contains("9.8.7"), "The available release can be opened from the notice"):
				return
			await story.capture("update-available-phone")
			await story.click(alert.message_label)
			if not tests.check(not alert.visible and shell.page_title.text == "Обновление" and shell.nav_settings.button_pressed, "Tapping the notice goes directly to Updates"):
				return
			var installed: Label = shell.update_page.version_label
			tests.check(installed.is_visible_in_tree() and installed.text == "Текущая версия " + Constants.VERSION, "Updates shows the installed version alongside the available release")
			tests.check(shell.update_page.status.text == "Доступная версия: 9.8.7" and shell.update_page.install.is_visible_in_tree() and not shell.update_page.progress.visible, "The checked version is ready for an explicit install action")
			var notes: Label = shell.update_page.notes
			tests.check(notes.is_visible_in_tree() and notes.text.begins_with("• На экране") and notes.text.contains("\n• На телефоне") and not notes.text.contains("Updates"), "Updates lists the release improvements in Russian")
			await story.capture("updates-available-light")
			await story.click(shell.back)
			tests.check(shell.settings_page.section_update.is_visible_in_tree(), "Back from the release returns to Settings")
		)

		await tests.it("drags the phone scrollbar to the last release note", func() -> void:
			await story.open(Vector2i(390, 844))
			var shell: AppView = story.shell
			var api: ReleaseFixture = ReleaseFixture.new()
			api.extra_notes = "\nНа телефоне стало проще открыть журнал соединения.".repeat(15)
			story.app.add_child(api)
			await shell.check_startup_update(api)
			var alert: AppAlert = shell.notice_overlay.alert
			if not await story.until(func() -> bool: return story.can_press_center(alert.message_label), "The release notice is reachable"):
				return
			await story.click(alert.message_label)
			var area: ScrollContainer = shell.update_page.notes_panel.viewport
			var slider: VScrollBar = area.get_v_scroll_bar()
			if not await story.until(func() -> bool: return story.can_press_center(slider), "Long release notes expose a scrollbar"):
				return
			var track: Rect2 = slider.get_global_rect()
			var start: Vector2 = Vector2(track.get_center().x, track.position.y + 2.0)
			var end: Vector2 = Vector2(start.x, track.end.y - 2.0)
			story.move_pointer(start)
			story.pointer_button(start, true)
			story.move_pointer(end, true)
			story.pointer_button(end, false)
			await story.frames()
			var last_line: float = shell.update_page.notes.get_global_rect().end.y
			tests.check(last_line <= area.get_global_rect().end.y, "Dragging the scrollbar reveals the last release note")
			tests.check(story.can_press_center(shell.update_page.install) and story.can_press_center(shell.back), "Install and Back remain reachable while reading the last note")
		)

		await tests.it("keeps a VPN error visible before offering an update once", func() -> void:
			await story.open(Vector2i(320, 480))
			var shell: AppView = story.shell
			var api: ReleaseFixture = ReleaseFixture.new()
			story.app.add_child(api)
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 501})
			shell.present(story.view)
			await shell.check_startup_update(api)
			var alert: AppAlert = shell.notice_overlay.alert
			tests.check(alert.message_label.text == VpnPresentation.error_message(501), "The update does not replace a VPN failure")
			await story.click(alert.dismiss)
			await story.until(func() -> bool: return alert.visible and alert.message_label.text.contains("9.8.7"), "The deferred update appears when the alert area is free")
			await story.click(alert.dismiss)
			await shell.check_startup_update(api)
			tests.check(not alert.visible and shell.nav_home.button_pressed, "Closing the update stays on Home and does not repeat the notice")
		)

		await tests.it("keeps a failed startup update check silent", func() -> void:
			await story.open()
			var api: ReleaseFixture = ReleaseFixture.new()
			api.phase = "check_failed"
			story.app.add_child(api)
			await story.shell.check_startup_update(api)
			tests.check(not story.shell.notice_overlay.alert.visible and story.shell.home.power.is_visible_in_tree(), "A failed background check leaves Home usable without a warning")
		)

		await tests.it("checks for app updates when entering Settings", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			var shell: AppView = story.shell
			await story.click(shell.nav_settings)
			await story.click(shell.settings_page.section_update)
			tests.check(shell.page_title.text == "Обновление" and shell.update_page.check.is_visible_in_tree(), "Settings opens the update check")
			tests.check(shell.update_page.version_label.text == "Текущая версия " + Constants.VERSION, "The installed version stays visible")
			tests.check(shell.update_page.status.text == "Доступная версия: нет связи", "The automatic check keeps the available-version label visible when the service is unreachable")
			tests.check(not shell.update_page.install.visible, "An unavailable backend does not offer installation")
			tests.check(not shell.update_page.notes.is_visible_in_tree(), "No release notes appear without an available update")
			tests.check(not shell.notice_overlay.alert.visible, "Entering while the local service is starting does not show a premature toast")
			await story.capture("updates-phone")
			await story.click(shell.update_page.check)
			tests.check(shell.update_page.status.text == "Доступная версия: нет связи" and not shell.update_page.install.visible, "The check can be retried manually")
			tests.check(shell.notice_overlay.alert.visible and shell.notice_overlay.alert.message_label.text == "Служба TunGo не ответила. Подождите и нажмите «Проверить» снова.", "An explicit failed check explains how to retry")
			tests.check(not shell.notice_overlay.alert.code_label.visible, "The update toast keeps diagnostic codes out of the guidance")
			await story.capture("updates-error-phone")
			await story.click(shell.notice_overlay.alert.dismiss)
			tests.check(not shell.notice_overlay.alert.visible and not shell.update_page.check.disabled, "Dismissing the toast leaves the retry action available")
		)

		await tests.it("changes theme and display scale without reconnecting or losing the selected profile", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_appearance)
			await story.choose(story.shell.appearance_page.scale_picker, 1)
			tests.check(story.shell.appearance_page.scale_picker.get_item_text(story.shell.appearance_page.scale_picker.selected) == "125 %", "The interface supports a larger display scale")
			await story.choose(story.shell.appearance_page.scale_picker, 0)
			await story.choose(story.shell.appearance_page.theme_picker, 1)
			tests.check(story.shell.appearance_page.theme_picker.selected == 1, "Light mode is selected")
			await story.choose(story.shell.appearance_page.theme_picker, 2)
			await story.click(story.shell.back)
			await story.click(story.shell.settings_page.section_appearance)
			tests.check(story.shell.appearance_page.theme_picker.selected == 2, "Dark mode stays selected after reopening Appearance")
			await story.click(story.shell.nav_home)
			await story.capture("classic-dark")
			await story.click(story.shell.home.add_profile)
			var name_field: LineEdit = story.shell.dialog_manager.current_dialog.get_node("%ProfileName") as LineEdit
			tests.check(name_field.is_visible_in_tree(), "Profile import remains available after changing appearance")
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.profile.get_item_text(story.shell.home.profile.selected) == "Тестовый профиль 1" and story.connections == 0, "Changing appearance preserves the profile without requesting VPN")
		)
	)
	await tests.finish()

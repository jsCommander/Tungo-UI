extends Node

# --- Constants ---

class ReleaseFixture extends VpnApiClient:
	var phase: String = "available"

	func check_for_update(_current: String) -> Response:
		await get_tree().process_frame
		return Response.new(Outcome.OK, "", {"phase": phase, "version": "9.8.7"})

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
		await tests.it("offers desktop exit without the tray and allows cancellation", func() -> void:
			await story.open(Vector2i(900, 600))
			await story.click(story.shell.nav_settings)
			var button: Button = story.shell.settings_page.section_quit
			if not tests.check(button.is_visible_in_tree() and story.fits(button), "Quit is reachable in Settings"):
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

		await tests.it("shows button focus only during keyboard navigation", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			await story.click(story.shell.nav_settings)
			tests.check(story.shell.nav_settings.get_theme_stylebox("focus") is StyleBoxEmpty, "A click leaves no button outline")
			await story.key(KEY_TAB)
			var button: BaseButton = get_viewport().gui_get_focus_owner() as BaseButton
			if tests.check(button != null, "Tab reaches a button"):
				var outline: StyleBoxFlat = button.get_theme_stylebox("focus") as StyleBoxFlat
				tests.check(outline != null and outline.border_color.b > outline.border_color.r, "Keyboard focus has a cool outline")
				await story.capture("keyboard-focus")
			await story.click(story.shell.nav_settings)
			tests.check(story.shell.nav_settings.get_theme_stylebox("focus") is StyleBoxEmpty, "Clicking after Tab hides the outline")
			await story.capture("pointer-focus")
		)

		await tests.it("offers profile import on first launch and cancels without changing connection state", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			tests.check(story.shell.home.power.text == "Добавить профиль" and story.shell.home.hero_status.text == "Нет профилей", "An empty store offers import, not a fictional server or connection")
			tests.check(story.fits(story.shell.home.profile) and story.shell.home.profile.disabled and story.fits(story.shell.home.add_profile) and not story.shell.home.add_profile.disabled, "First launch keeps the selector disabled and enables import in the header")
			await story.capture("first-launch")
			await story.click(story.shell.home.power)
			tests.check(story.shell.dialog_manager.is_open, "The primary action opens profile import")
			await story.capture("import-sources")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.power.text == "Добавить профиль" and story.connections == 0, "Cancel returns to the unchanged empty Home page")
		)

		await tests.it("uses the available space above the phone navigation for a long profile list", func() -> void:
			var previous_embedding: bool = get_window().gui_embed_subwindows
			get_window().gui_embed_subwindows = true
			await story.open(Vector2i(320, 480), 12)
			var shell: AppView = story.shell
			var selector: KitSelect = shell.home.profile
			tests.check(selector.global_position.x == 10.0 and selector.get_global_rect().end.x == 310.0, "The narrow Home selector keeps equal side margins")
			var graphical: bool = DisplayServer.get_name() != "headless"
			if graphical:
				get_window().grab_focus()
				await story.until(get_window().has_focus, "The fixture window has desktop focus")
			await story.click(selector)
			var popup: PopupPanel = selector.choices_popup
			tests.check(popup.visible, "The profile list is open")
			var navigation_top: float = minf(shell.nav_home.get_screen_transform().origin.y, shell.nav_settings.get_screen_transform().origin.y)
			tests.check(popup.position.y < navigation_top, "The list opens above Home and Settings")
			if graphical:
				# The headless display clamps popup dimensions to their minimum.
				var popup_bottom: float = popup.position.y + popup.size.y
				var power_top: float = shell.home.power.get_screen_transform().origin.y
				tests.check(power_top < popup_bottom and popup_bottom < navigation_top, "The list uses the space past Connect and ends before Home and Settings")
				tests.check(selector.choices.get_v_scroll_bar().visible, "Profiles that do not fit remain accessible by scrolling")
			await story.key(KEY_ESCAPE, popup)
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
			tests.check(shell.nav_home.icon == preload("res://assets/ui/icons/lucide/house.svg") and shell.nav_settings.icon == preload("res://assets/ui/icons/lucide/settings.svg"), "Both mobile navigation buttons show their section icons")
			await story.capture("home-phone")
			var selector: KitSelect = shell.home.profile
			var popup: PopupPanel = selector.choices_popup
			var choices: ItemList = selector.choices
			tests.check(selector.icon == choices.get_item_icon(0) and selector.accessibility_description == "WSS", "Home shows the selected WSS profile badge")
			tests.check(selector.item_count == 3 and selector.get_item_text(0) == story.view.profiles[1].name, "Home skips the invalid saved selection")
			await story.choose(selector, 1)
			tests.check(not shell.home.power.disabled and SD.selected_profile_id == story.view.profiles[2].id, "Filtered choice maps to the correct profile ID")
			tests.check(selector.icon == choices.get_item_icon(1) and selector.accessibility_description == "UDP", "Changing the selected profile updates the Home badge")
			await story.click(selector)
			tests.check(popup.visible and choices.get_item_icon(0) != null and choices.get_item_icon(1) != null and choices.get_item_icon(2) != null, "The profile menu shows badges for each transport")
			var selector_screen: Transform2D = selector.get_screen_transform()
			var selector_bottom: float = selector_screen.origin.y + selector.size.y * selector_screen.get_scale().y
			tests.check(float(popup.position.y) - selector_bottom >= 5.0 * selector_screen.get_scale().y, "The dropdown is visibly separated from the selector")
			tests.check(choices.get_item_custom_fg_color(1) == choices.get_theme_color("choice_color") and choices.get_item_custom_fg_color(0) == Color(), "Only the selected profile uses the accent text color")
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
			var settings_button: Rect2 = shell.settings_page.section_profiles.get_global_rect()
			tests.check(settings_button.position.x == 10.0 and settings_button.end.x == 380.0, "Settings buttons keep equal side margins")
			tests.check(shell.settings_page.section_profiles.global_position.y < shell.settings_page.section_logs.global_position.y and shell.settings_page.section_logs.global_position.y < shell.settings_page.section_appearance.global_position.y and shell.settings_page.section_routing.global_position.y < shell.settings_page.section_about.global_position.y, "Phone Settings follow the sidebar order, with About last")
			var links: Array[Button] = [
				shell.settings_page.section_appearance, shell.settings_page.section_profiles, shell.settings_page.section_logs,
				shell.settings_page.section_sound, shell.settings_page.section_update, shell.settings_page.section_about,
			]
			for link: Button in links:
				await story.click(link)
				tests.check(story.fits(shell.page_title) and shell.nav_settings.button_pressed, "The chosen section has a readable header while Settings stays active")
				if link == shell.settings_page.section_logs:
					var bar: VScrollBar = shell.journal_screen.log_scroll.get_v_scroll_bar()
					tests.check(shell.journal_screen.log_text.is_visible_in_tree() and shell.journal_screen.log_follow.button_pressed and absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and shell.nav_settings.button_pressed, "The journal opens at the latest records with following enabled while Settings stays active")
				if link == shell.settings_page.section_appearance:
					tests.check(story.fits(shell.appearance_page.scale_picker) and shell.appearance_page.theme_field.global_position.y >= shell.appearance_page.scale_field.get_global_rect().end.y, "Phone Appearance shows one selector per row")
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
					tests.check(story.fits(row.status_badge) and row.status_badge.text == "Недействителен" and not row.edit_button.disabled and not row.delete_button.disabled, "Invalid profiles stay visible and editable")
					var active_row: ProfileRow = shell.profiles_page.profile_rows.get_child(2) as ProfileRow
					tests.check(story.fits(active_row.status_badge) and active_row.status_badge.text == "Активен" and active_row.edit_button.disabled and active_row.delete_button.disabled, "Only the running profile is marked active and locked")
					for marked: ProfileRow in [row, active_row]:
						tests.check(marked.status_badge.global_position.x > marked.transport_badge.global_position.x and absf(marked.status_badge.get_global_rect().get_center().y - marked.transport_badge.get_global_rect().get_center().y) <= 1, "The status sits immediately beside the transport badge")
					tests.check(row.get_global_rect().position.x == settings_button.position.x and row.get_global_rect().end.x == settings_button.end.x, "Profiles align with Settings buttons")
					tests.check(row.title_label.global_position.x - row.global_position.x == row.get_global_rect().end.x - row.delete_button.get_global_rect().end.x, "Profile names and actions have equal inner padding")
					for profile_index: int in transports.size():
						var profile_row: ProfileRow = shell.profiles_page.profile_rows.get_child(profile_index) as ProfileRow
						tests.check(profile_row.endpoint_label.global_position.y >= profile_row.title_label.get_global_rect().end.y and profile_row.transport_badge.global_position.y >= profile_row.endpoint_label.get_global_rect().end.y, "The badges follow the title and server address on a third line")
						tests.check(story.fits(profile_row.transport_badge) and profile_row.transport_badge.accessibility_name == transports[profile_index].to_upper() and (profile_index == 0 or profile_row.transport_badge.texture == choices.get_item_icon(profile_index - 1)), "Profiles and the selector show the same readable transport badge")
					tests.check(story.fits(shell.back) and story.fits(row.edit_button) and story.fits(row.delete_button) and shell.profiles_import.position.x > shell.page_title.position.x, "Profiles show a reachable back arrow, header add button and row actions")
					tests.check(shell.profiles_import.icon == shell.home.add_profile.icon and shell.profiles_import.icon != null and shell.profiles_import.size == shell.home.add_profile.size, "The Profiles plus has the same appearance and dimensions as on Home")
					await story.capture("profiles-phone")
					story.resize(Vector2i(1040, 700))
					await story.frames()
					tests.check(shell.nav_profiles.icon == preload("res://assets/ui/icons/lucide/files.svg") and shell.nav_logs.icon == preload("res://assets/ui/icons/lucide/scroll-text.svg") and shell.nav_profiles.button_pressed, "The sidebar shows distinct profile and log icons and marks the active section")
					await story.capture("profiles-desktop")
					story.resize(Vector2i(320, 480))
					await story.frames()
					await story.capture("profile-badges-small")
					tests.check(story.fits(shell.profiles_import) and story.fits(row.transport_badge) and story.fits(row.edit_button) and story.fits(row.delete_button), "Profile management and the transport badge fit on a 320×480 phone")
					story.resize(Vector2i(390, 844))
					await story.frames()
				if link == shell.settings_page.section_about:
					tests.check(story.fits(shell.about_page.about_version) and shell.about_page.about_version.text == "Версия " + str(ProjectSettings.get_setting("application/config/version")), "About shows the current application version")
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
			await story.open()
			var shell: AppView = story.shell
			var api: ReleaseFixture = ReleaseFixture.new()
			story.app.add_child(api)
			await shell.check_startup_update(api)
			var alert: AppAlert = shell.notice_overlay.alert
			await story.until(func() -> bool: return alert.visible and alert.modulate.a == 1.0, "Startup shows the available release")
			tests.check(alert.message_label.text.contains("9.8.7") and alert.get_global_rect().end.y < shell.navigation.global_position.y, "The release version appears above phone navigation")
			await story.capture("update-available-phone")
			await story.click(alert.message_label)
			tests.check(not alert.visible and shell.page_title.text == "Обновление" and shell.nav_settings.button_pressed, "Tapping the notice goes directly to Updates")
			tests.check(shell.update_page.status.text == "Доступная версия: 9.8.7" and story.fits(shell.update_page.install) and not shell.update_page.progress.visible, "The checked version is ready for an explicit install action")
			await story.click(shell.back)
			tests.check(story.fits(shell.settings_page.section_update), "Back from the release returns to Settings")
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
			tests.check(not story.shell.notice_overlay.alert.visible and story.fits(story.shell.home.power), "A failed background check leaves Home usable without a warning")
		)

		await tests.it("checks for app updates when entering Settings", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			var shell: AppView = story.shell
			await story.click(shell.nav_settings)
			await story.click(shell.settings_page.section_update)
			tests.check(shell.page_title.text == "Обновление" and story.fits(shell.update_page.check), "Settings opens the update check")
			tests.check(shell.update_page.version_label.text == "Текущая версия " + Constants.VERSION, "The installed version stays visible")
			tests.check(shell.update_page.status.text == "Доступная версия: нет связи", "The automatic check keeps the available-version label visible when the service is unreachable")
			var version_label: Label = shell.update_page.version_label
			tests.check(version_label.get_theme_font_size("font_size") == shell.update_page.status.get_theme_font_size("font_size"), "Both version rows use the same text size")
			tests.check(version_label.get_theme_color("font_color") == version_label.get_theme_color("font_color", "KitStatusValue"), "The installed version uses the normal status text color")
			tests.check(not shell.update_page.install.visible, "An unavailable backend does not offer installation")
			tests.check(not shell.notice_overlay.alert.visible, "Entering while the local service is starting does not show a premature toast")
			await story.capture("updates-phone")
			await story.click(shell.update_page.check)
			tests.check(shell.update_page.status.text == "Доступная версия: нет связи" and not shell.update_page.install.visible, "The check can be retried manually")
			tests.check(shell.notice_overlay.alert.visible and shell.notice_overlay.alert.message_label.text == "Служба TunGo не ответила. Подождите и нажмите «Проверить» снова.", "An explicit failed check explains how to retry")
			tests.check(not shell.notice_overlay.alert.code_label.visible, "The update toast keeps diagnostic codes out of the guidance")
			tests.check(story.fits(shell.notice_overlay.alert), "The update error toast fits the phone layout")
			await story.capture("updates-error-phone")
			await story.click(shell.notice_overlay.alert.dismiss)
			tests.check(not shell.notice_overlay.alert.visible and not shell.update_page.check.disabled, "Dismissing the toast leaves the retry action available")
		)

		await tests.it("changes theme and display scale without reconnecting or losing the selected profile", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_appearance)
			tests.check(story.shell.appearance_page.theme_field.global_position.y >= story.shell.appearance_page.scale_field.get_global_rect().end.y, "Desktop Appearance shows one selector per row")
			await story.choose(story.shell.appearance_page.scale_picker, 1)
			tests.check(story.shell.appearance_page.scale_picker.get_item_text(story.shell.appearance_page.scale_picker.selected) == "125 %", "The interface supports a larger display scale")
			await story.choose(story.shell.appearance_page.scale_picker, 0)
			var captions: Array[Label] = [story.shell.appearance_page.scale_field.label, story.shell.appearance_page.theme_field.label]
			await story.choose(story.shell.appearance_page.theme_picker, 1)
			var light: Color = story.shell.background.color
			for caption: Label in captions:
				tests.check(story.fits(caption) and caption.get_theme_color("font_color") == story.shell.page_title.get_theme_color("font_color"), "Field labels use the heading color in the light theme")
			await story.choose(story.shell.appearance_page.theme_picker, 2)
			tests.check(story.shell.background.color.get_luminance() < light.get_luminance(), "Choosing a dark theme changes the visible panel")
			for caption: Label in captions:
				tests.check(story.fits(caption) and caption.get_theme_color("font_color") == story.shell.page_title.get_theme_color("font_color"), "Field labels use the heading color in the dark theme")
			await story.click(story.shell.nav_home)
			await story.capture("classic-dark")
			await story.click(story.shell.home.add_profile)
			var name_field: LineEdit = story.shell.dialog_manager.current_dialog.get_node("%ProfileName") as LineEdit
			tests.check(story.fits(name_field), "The import form uses the application theme and remains reachable")
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.profile.get_item_text(story.shell.home.profile.selected) == "Тестовый профиль 1" and story.connections == 0, "Changing appearance preserves the profile without requesting VPN")
		)
	)
	await tests.finish()

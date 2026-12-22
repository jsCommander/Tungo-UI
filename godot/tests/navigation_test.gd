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
	await tests.describe("Navigation and appearance", func() -> void:
		await tests.it("offers profile import on first launch and cancels without changing connection state", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			tests.check(story.shell.home.power.text == "Добавить профиль" and story.shell.home.connection_status.text == "Добавьте профиль", "An empty store offers import, not a fictional server or connection")
			await story.click(story.shell.home.power)
			tests.check(story.shell.dialog_manager.is_open, "The primary action opens profile import")
			await story.capture("import-sources")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.power.text == "Добавить профиль" and story.connections == 0, "Cancel returns to the unchanged empty Home page")
		)

		if OS.has_feature("macos"):
			await tests.it("offers one action for macOS VPN service setup", func() -> void:
				await story.open(Vector2i(850, 620), 1)
				tests.check(not story.shell.dialog_manager.is_open, "Opening TunGo does not show the setup dialog")
				var answers: Array[bool] = []
				SB.macos_service_setup_requested.emit(false, func(accepted: bool) -> void: answers.append(accepted))
				await story.frames()
				var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
				var panel: DialogPanel = dialog.get_node("%Panel") as DialogPanel
				var title: Label = dialog.get_node("%Title") as Label
				var note: Label = dialog.get_node("%Note") as Label
				var cancel: Button = dialog.get_node("%Cancel") as Button
				var confirm: Button = dialog.get_node("%Confirm") as Button
				tests.check(panel.caption == "Настроить службу VPN" and not title.is_visible_in_tree(), "The setup title is in the dialog header only")
				tests.check("Без службы VPN подключение невозможно" in note.text and "macOS запросит права администратора" in note.text, "The prompt explains why setup needs administrator permission")
				tests.check(not cancel.is_visible_in_tree() and confirm.text == "Настроить" and confirm.theme_type_variation == &"KitSuccessAction", "Set up is the only visible action and uses the accent style")
				tests.check(absf(confirm.get_global_rect().get_center().x - panel.get_global_rect().get_center().x) <= 1.0, "The single action is centered in the dialog")
				tests.check(answers.is_empty(), "Showing the prompt does not authorize setup")
				await story.capture("macos-vpn-service-consent")
				await story.click(confirm)
				tests.check(answers == [true] and not story.shell.dialog_manager.is_open, "Clicking Set up authorizes setup and closes the prompt")
			)

		await tests.it("uses the available space above the phone navigation for a long profile list", func() -> void:
			var previous_embedding: bool = get_window().gui_embed_subwindows
			get_window().gui_embed_subwindows = true
			await story.open(Vector2i(320, 480), 12)
			var shell: AppView = story.shell
			var selector: KitSelect = shell.home.profile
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

		await tests.it("opens every phone section from Settings and returns Home", func() -> void:
			await story.open(Vector2i(390, 844), 3)
			var shell: AppView = story.shell
			var transports: Array[String] = ["wss", "udp", "tcp"]
			var endpoints: Array[String] = ["wss://example.invalid:443/ws", "udp://example.invalid:9090", "tcp://example.invalid:8080"]
			for index: int in transports.size():
				var profile: ProfileInfo = story.view.profiles[index]
				story.view.profiles[index] = ProfileInfo.from_wire({
					"id": profile.id, "name": profile.name, "endpoint": endpoints[index],
					"transport": transports[index],
				})
			shell.present(story.view)
			tests.check(shell.nav_home.icon == preload("res://assets/ui/icons/lucide/house.svg") and shell.nav_settings.icon == preload("res://assets/ui/icons/lucide/settings.svg"), "Both mobile navigation buttons show their section icons")
			await story.capture("home-phone")
			var selector: KitSelect = shell.home.profile
			var popup: PopupPanel = selector.choices_popup
			var choices: ItemList = selector.choices
			tests.check(selector.icon == choices.get_item_icon(0) and selector.accessibility_description == "WSS", "Home shows the selected WSS profile badge")
			await story.choose(selector, 1)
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
			await story.click(shell.nav_settings)
			tests.check(not shell.home.home_header.is_visible_in_tree(), "The TunGo header only appears on Home")
			tests.check(shell.settings_page.settings_sections.is_visible_in_tree() and shell.page_title.text == "Настройки", "Settings show the section links")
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
					for profile_index: int in transports.size():
						var profile_row: ProfileRow = shell.profiles_page.profile_rows.get_child(profile_index) as ProfileRow
						tests.check(story.fits(profile_row.transport_badge) and profile_row.transport_badge.accessibility_name == transports[profile_index].to_upper() and profile_row.transport_badge.texture == choices.get_item_icon(profile_index), "Profiles and the selector show the same readable transport badge")
					tests.check(story.fits(shell.back) and story.fits(row.edit_button) and story.fits(row.delete_button) and shell.profiles_import.position.x > shell.page_title.position.x, "Profiles show a reachable back arrow, header add button and row actions")
					tests.check(shell.profiles_import.icon == shell.home.add_profile.icon and shell.profiles_import.icon != null and shell.profiles_import.size == shell.home.add_profile.size, "The Profiles plus has the same appearance and dimensions as on Home")
					await story.capture("profiles-phone")
					story.resize(Vector2i(1040, 700))
					await story.frames()
					tests.check(shell.nav_profiles.icon == preload("res://assets/ui/icons/lucide/files.svg") and shell.nav_logs.icon == preload("res://assets/ui/icons/lucide/scroll-text.svg") and shell.nav_profiles.button_pressed, "The sidebar shows distinct profile and log icons and marks the active section")
					await story.capture("profiles-desktop")
					story.resize(Vector2i(320, 480))
					await story.frames()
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
